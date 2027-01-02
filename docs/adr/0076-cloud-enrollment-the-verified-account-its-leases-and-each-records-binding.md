# ADR 0076: Cloud enrollment: the verified account, its leases and each record's binding

- **Status:** accepted: the developer's rulings on ADR 0039 (1.5.1, 2026-10-11: option B of the reinstall recovery
  options) and on the fifteen sections added to it after its decision (1.5.1 to 1.10, 2026-10-11 to 2026-10-30), with
  ADR 0045's change to the alert extension, as they stand in 1.11 (83). It states the design those sections built one
  review at a time (BACKLOG item 186; the developer, 2026-11-01); ADR 0039 keeps its decision as made.
  Each defect, the review that found it and the ruling: the BACKLOG items named below. Amended 2026-11-16 (BACKLOG item
  123's remainder; the developer's ruling, item 248's round d): a binding that cannot be written when its record is made, or
  read, is owed and written later, to the account in force when the record was made (section 4); the amendment's
  example and the restore's rebuild made right in round d2 (2026-11-17; GPT-6-d.5 and d.6).
- **Amended by ADR 0094, since superseded with it by ADR 0097 (the next note)** (1.14): a record can be made while the enrollment file cannot be read (the launch's recovery
  with the app on screen before the phone's keys arrive), where this record knew of none; its binding is owed and
  written at the file's first read, as this record has it. And a binding written to the account can be turned to the
  hold afterwards, in that one case; nothing binds a record at an upload, as before.
- **Amended by ADR 0097** (1.14's round h; the developer, 2026-11-18), in ADR
  0094's place: section 4's binding owed while the file cannot be read is written at the file's first read as the
  backup rule decided it when the record was made (to no account for a record made while backup was off or not known;
  otherwise, as before, to the account the file names then); and no binding is changed once written, ADR 0094's one
  change toward the hold having gone with it.
- **Corrected** (round i, 2026-11-18; BACKLOG item 252, the documents sweep): section 4's binding rule and the
  pruning's list name ADR 0097's decision 7.
- **Amended by ADR 0098** (round j; the developer, 2026-11-19):
  a record written again under its first ID is bound only to the account its first
  writing was tied to (its binding's, or its copy's), or to none, never to the account verified at its second writing;
  and the bindings' pruning waits until the evidence signer has named the lines it still owes (the paragraph on the
  pruning below).
- **Corrected** (round j2, 2026-11-19; BACKLOG item 252, round j's documents sweep): section 4's sentence on a record
  written again names ADR 0098, which superseded ADR 0097's decision 7.
- **Amended 2026-12-27** (1.18, BACKLOG 290; the design is `docs/design/1.18/full-iphone.md`, ruled 2026-12-26): a record's binding that can't be written is
  used from memory, and stops nothing (sections 1 and 4).
- **Date:** 2026-11-04
- **Summary:** An installation uses iCloud only after the owner verifies it with Face ID, Touch ID or the passcode; each
  record uploads only to the account it was bound to when it was made, and a restored record is held.

## Context

Deleting and reinstalling the app must not turn a new app PIN into access to the old iCloud evidence, and a phone
restored from a backup, or signed into another iCloud account, must not upload one account's evidence to another or
read another's. ADR 0039 (1.5.1) decided that the owner verifies each installation and iCloud account with iOS's
device-owner authentication, that every iCloud step needs a lease on the verified account, and that each record is
bound to an account when it is made. Fifteen sections followed, from reviews, audits and the developer's reports: the
screens' words, a temporary iCloud answer that is not an account change, the iCloud-copies check, the bindings' size
and durability, a restore that holds every restored record, the alert switch's "off", and a restored record's reads.
This record states the design they built, as it stands; ADR 0039 lists them, each with the section here that states it
now.

The design holds against someone who knows the app PIN, or sets a new one after a reinstall, but cannot pass the
device-owner check; against a restore from a device backup, which leaves the grant's file out; against a change of
iCloud account; and against a network that answers nothing or answers late. It decides which iCloud account an
installation may use: it does not say who made a record (evidence signing, from ADR 0065 on, signs this phone's
records), it revokes nothing on a server, and it does not hold against a modified client, an older build, a
compromised iOS or deletion through Apple's own controls (ADR 0039). How an upload's writes are ordered and timed,
ADR 0075 states.

## Decision

### 1. The grant

- One file, `Application Support/CloudEnrollment/state.json`, holds the account this installation is verified for,
  each record's account binding (section 4) and the restore's notes (section 6). It is written atomically, protected
  until the first unlock after a restart, excluded from device backups, and synced to the storage medium before the
  write returns (`F_FULLFSYNC`; item 153's MAL-07); a sync that fails is logged, and the state written then survives a
  kill, not a power cut. It goes with the app when the app is deleted, and nothing in the Keychain recreates it.
- A file that cannot be read (before the first unlock after a restart, corrupt, or of a later version) grants nothing
  and is never overwritten: it is read again at its next use. A write that fails grants nothing and invalidates the
  account in use. **Since 1.18** that holds for the writes that decide whose iCloud is used: a verification, another account seen, and its lifting.
  A write that only notes something of records, or that the alerts were set up (ADR 0100), ends no upload when it fails,
  and Settings says nothing of it on an installation that was verified: its verification was saved, whether or not iCloud has named the account again since the start.
- The owner verifies with Settings' Verify iCloud access, while disarmed and with the app active: Face ID, Touch ID or
  the passcode (`deviceOwnerAuthentication`), then a second lookup that must name the same account under the same
  generation (`CloudEnrollment.enroll`). A device without a passcode cannot verify, and cancelling or failing changes
  nothing. Under Guided Access iOS holds that sheet until Guided Access ends, so the check refuses at once: Settings
  greys the button out and says why, and a verification that fails with Guided Access on while access is not verified
  says so (item 135), unless a save of this file is still outstanding and fails again when the verification tries it
  once more: then it says the storage message, whose remedy comes first (item 277's task 2). While access is verified, a
  failed verification says nothing: a lookup during it may have named the verified account (item 277).
- No background path shows an authentication prompt.

### 2. Leases

- Every iCloud entry point first resolves the account's identity (`fetchUserRecordID`, within 10 s) and takes a lease
  (`acquireCloudLease`): the account and the current generation (`CloudEnrollment.Lease`), given only for the account
  this installation is verified for. Queued work, retries and returned results keep the lease they began with, and
  every step after a wait checks that it is still current (`isCurrent`).
- A lookup that names another account than the one resolved before, iCloud's answer that there is no account, and
  iOS's account-changed notice invalidate: a new generation, every lease in flight void and every operation under way
  cancelled (`invalidateAccountResolution`). Section 3 says what a temporary answer does.
- An identity failure is never permission: no lease is given on it.
- Another account named while this installation is verified for one is noted in the file (`observedDifferentAccount`):
  records made from then on are held (section 4), until the verified account is named again or the new one is
  verified. Verifying the new account adopts no record already held.
- Turning cross-device alerts off, which removes them for the whole account, always needs a new device-owner check,
  even on a verified installation, and the same account before and after it; the saved choice changes only once
  CloudKit reports the change (`authorizeAccountControl`, `setCrossDeviceAlerts`). The automatic setups, at the arm
  and when a network path comes back, only create. A change made with the switch, begun or ended since a setup began
  or under way when it reaches a step, supersedes the setup: it saves nothing more (`automaticSetupWanted`; item 165's
  A3). A subscription save already sent when the owner turns alerts off can still land after the removal.

### 3. A temporary answer is not an account change

- The identity lookup tells its answers apart (`CloudExfiltrator.identityLookup`). A name resolves the account.
  iCloud's answer that there is none (`.notAuthenticated`, or no name) invalidates, and so does anything unclassified.
  A transient failure denies only its caller's request and goes on record for the pending sweep, with the server's wait
  when it named one, leaving every lease, every save under way and the verified state as they are. Transient: the
  network class, a bare transport error, the 10 s deadline, Apple's throttles and outages, and an account that is
  there but not ready yet (`accountTemporarilyUnavailable`) (item 152's lead 1, item 155's A3 and S2).
- iOS's account status, which Home and Settings refresh, follows the same rule (`applyAccountStatus`): no account or
  restricted invalidates; any other answer that is not ready (temporarily unavailable, could not determine, an error,
  its own 10 s deadline) only goes on record for the sweep (item 155's A2). Since 1.16 (ADR 0116): "temporarily
  unavailable" is a state of its own, shown as such; a check that a naming lookup or iCloud's error 36 asks for notes
  nothing for the sweep, and error 36 at an upload names no refusal.
- An evidence push denied by a transient lookup gives the escalation (ADR 0001) that failure's class: the network
  class reads as interference; a throttle or an outage as a refusal, which Home shows and which never sounds the
  jamming siren; since 1.16 an account not ready yet (error 36) names no refusal (ADR 0116). A push held by its record's binding gives no verdict. The pending sweep's own
  lookup: ADR 0075, section 5.

### 4. Each record's binding

- Each record this phone makes, and each watch's heartbeat session, is bound to an account when it is made
  (`registerLocalEvent`, `registerSession`), before its journal line and before any capture or upload: to the verified
  account; or to none, an empty binding that holds it for good, before the first verification, after another account
  was seen (section 2), or while iCloud backup is off or its switch cannot be read (ADRs 0047 and 0097; a record
  written again under its first ID goes only where its first writing went, ADR 0098). Nothing binds a record
  later, at an upload.

  **Amended (round d):** a binding that cannot be written when its record is made (a full disk) is owed with the account
  it was to take, and goes with the next write that succeeds, the restore's one-time rebuild of the bindings too, which
  leaves such a record to its binding (round d2); one that cannot be read then (the file before the first unlock after
  a restart) is written at the file's first read, before anything that read starts can change the account, to the
  account the file names then. Either way it is the account in force when the record was made, never one verified
  after it. Before, such a record was held for good as of no verified account. No record is known today to be made
  while the file's protection blocks reading it (the record of an armed session interrupted by a restart waits for
  the unlock, or for the app to become active: `recoverInterruptedSessionIfNeeded`), so that part stands as a
  safeguard; a damaged file stays unread and is never written over, and the records made meanwhile stay held. The
  owed bindings are in memory: a process that ends before the write leaves the record held, as before.

  **Amended 2026-12-27 (1.18):** until it is written, an owed binding answers every question that a written one does. So an event made on a full iPhone uploads, with
  its alert, to the account it was made under, while Malinois runs; before, it waited for a write that worked. At each sending that account still has to be the one that
  iCloud names, so no event goes to an account verified later. The write is tried again every five minutes while armed and at each return to the screen. Copies from
  another device are shown although their supplier can't be written. Tests: `Item290FullPhoneUploadsTests`.

  **Amended (round h, ADR 0097):** for a binding that could not be read when its record was made, whether the record
  is held by the backup rule is fixed at that moment (backup off, or not known: to no account), and what the file says
  of the account is read at the file's first read, as above. No binding is changed once written.
- A record uploads only to the account it is bound to, under a current lease (`authorizeUpload`); a copy from another
  device never uploads.
- A verified installation that is offline, or relaunched before iCloud answers, binds new records to its verified
  account, and they upload once iCloud names that account again (`newEventsBindToVerifiedAccount`, the rule binding
  follows).
- Each copy a fetch brings is bound to the account that supplied it (`registerRemoteEvents`), and the file is written
  only when a copy is new (item 152's lead 20). A fetch's results count only under a lease still current, and only for
  records the lease's account may read (section 5).
- Once the complete log has been read, at launch and when the app comes back to the foreground, the bindings no record
  needs any longer are pruned (`pruneBindings`; item 153's MAL-08). Kept: the log's records (its own and copies),
  uploads under way, the bindings work still uses (fact pushes waiting their turn, and a capture from its record's
  registration until its upload ends), the live flood's record, the event limit's removals that the unsynced-removal
  marker has not read yet (item 114), the Pro watches whose heartbeat trails iCloud may still hold, the live watch,
  and the records still owed a writing (ADR 0098). Nothing is pruned until the evidence signer has named the lines it
  still owes (ADR 0098's decision 5), and a log not read from disk prunes nothing. A held record
  the log still holds keeps its empty binding; a record gone from the log that comes back from iCloud comes back as a
  copy, bound to the account that supplies it.

### 5. Reads

- Every read goes to the verified account's own iCloud, under its lease. A record this phone made is read only by the
  account it is bound to, and another device's copy by the account that supplied it (`authorizeRecord`), so a record
  held because nothing could upload when it was made refuses a copy under its ID. A restored record is section 6's.
- The alert extensions read no record and hold no entitlement for the container (ADR 0017's decision 5 ended in 1.8):
  they cannot check this installation's grant. The iPhone's shows the subscription's alert as sent, with two changes,
  each decided from the push alone: a tamper alert is Time Sensitive (ADR 0045), and one of a burst arrives quietly,
  in words that say so (ADR 0061). The watch's does the same for iCloud's alerts (ADR 0052). Device and sensor wording
  waits for a shared authorization design (ADR 0039); the app shares no storage with its extensions.

### 6. A restore, and records older than 1.5.1

- The grant's file is excluded from device backups, so a phone restored from its backup has neither the grant nor the
  bindings. Once a complete log is readable, a one-time rebuild holds every first-hand record the log holds, tied to
  no account, whatever its history, and notes each as restored, its upload history unknown, in the same write as its
  binding (`holdRestoredEvents`, `restoredHolds`; item 163's codex-7, item 166's codex-29 and codex-31; the developer's
  rulings (a), hold rather than guess). Other devices' copies are left unbound, for the next fetch from the verified
  account to bind. An update from before 1.5.1 runs the same rebuild. A binding already there is never relabelled, nor
  one owed since its write failed (section 4; round d2).
- A restored record never uploads to any account; Share still saves a copy elsewhere. The byte limit never marks such
  a capture lost at once (ADR 0006's codex-24 amendment), nor one with no binding at all, as a restored record has
  until the rebuild runs (`uploadHistoryUnknown`; item 166's codex-32). A record that the seeding of 1.8.1 or earlier
  tied to no account carries no note and can be marked: a known limit, which SECURITY.md states.
- A restored record makes no claim of its own for a read: as for a record another device made, the account that
  supplied a copy under its ID reads it, and before any copy was seen there is nothing to read (item 180's A6; the
  developer's ruling (a), 2026-10-30).
- Records made after the restore bind as section 4 says. The cost is the owner's: with one account only, a restored
  record that had not reached iCloud before the backup never uploads, and a copy later deleted from iCloud is not put
  back for a restored record.

### 7. The iCloud-copies check

- After the launch's pull, and after Verify iCloud access, the phone looks for its 20 newest synced records bound to
  the verified account, under every name each can have in iCloud (item 87). Most of them gone, never a single one,
  reads as deleted: the phone puts back only the records bound to that account, and only while it is signed into
  that account; under another account it reports and uploads nothing, and with either account unknown it only
  reports. An answer that is not conclusive changes nothing. Nothing is checked before the first verification:
  nothing has gone up from such an installation (item 152's lead 13).
- Since 1.15 (ADR 0114, BACKLOG item 265's group 5): the check looks for the 10 newest synced records and 10 spread over
  the older ones, also at a return to the screen at most hourly, one check at a time, and puts back only the records
  iCloud no longer has.

### 8. The screens

- While a verified installation waits for iCloud, Home's iCloud row says "Waiting for iCloud". Its orange line, "iCloud
  is paused. Verify iCloud access in Settings to back up new events; Malinois won't upload events recorded before
  then.", shows only while new records bind to no account (never verified, or another account seen), and not while
  iCloud backup is off, whose own line says "iCloud backup is off: Malinois won't upload new events." (item 140's
  codex-1, item 168).
- The Event Log counts held records apart from the uploads still to go and offers Retry only for those; each held
  record says why it is held: no verified account, a different account, verification needed, the grant's file
  unreadable, or recorded while backup was off or its switch could not be read (`UploadHoldReason`). The screens
  read the state already known: they never prompt, look up the account or grant anything.
- Since 1.15 (ADR 0113, BACKLOG item 265's group 4): a grant's file read and damaged, or written by a newer version, has
  its own notice in Settings, and Verify iCloud access is greyed out while it lasts; the Event Log, Home's orange line,
  the arm check and the Test alert row point there. The way back without a reinstall is 1.16's.

## Consequences

- A new app PIN after a reinstall, or a phone restored from its backup, opens no iCloud evidence until the owner
  passes the device-owner check; whoever can pass it can authorize recovery and cloud access.
- A temporary iCloud answer, a throttle or a lookup past its deadline revokes nothing: the sweep tries again, and on a
  phone left armed under a network that passes nothing the escalation still gets its verdict.
- Evidence of an unknown account or of another account is held: never deleted, and never adopted.
- What the server has already accepted cannot be recalled: cancellation and the generation stop later work and refuse
  stale results, with no transaction across a change of Apple account.
- One flush more per record on the trigger path, for its binding.
- Reinstalls, account changes, iOS's authentication and background delivery need checks on a device beyond the tests:
  switching iCloud accounts on hardware is untested, an accepted limit, and the Simulator cannot restore a backup or
  cut power.
- Not taken: the account identity cached to skip the lookup (ADR 0075); record reads in the alert extensions, which
  cannot check this installation's grant.

## Amendment (2026-12-22, 1.17): the alerts' switch with no verified account, and one lookup after iOS's notice

From the full review of 1.17 (full-81 and full-82, BACKLOG 278).

- **With no verified account the alerts' switch is this iPhone's own** (`MonitoringEngine.alertsAreLocal`): none was ever verified
  here, another account has been seen since, or iOS says that there is none. "Off" then takes the same device-owner check and saves
  the choice on this iPhone alone, which ends its alerts to its Apple Watch (ADR 0043) and its own setups; it is asked again after the
  check whose the switch is, since the account can come back meanwhile. "On" takes no check, and notes the account's setup as owed, so
  that Settings, its iCloud page and the five-minute check see to it once the account is back. Before,
  the switch waited for a lease that could not come, so it went back to on for good, and Settings warned of an account that nothing
  the owner wanted needed. iCloud is asked first: where it names the verified account, the change is the account's, as section 2 says.
  Alerts that any device has set up in the account stay, and Settings says so beside the switch. A verified installation that only
  waits for iCloud is not one of these: its change fails, and says so, as before. **A limit:** turned off here and then signed in
  again, the switch reads off while the account's alerts are still set up. They go on coming; turning it on and off again removes them.
- **After iOS's account-changed notice the name is looked up once** (`nameAnAwaitedAccount`), when iOS then says that the account is
  ready, this installation was verified before and Pro is active; and again as Settings opens, for a notice whose lookup failed or
  came before iOS had an account again. Without Pro nothing else looks an account up, so another one seen for a moment would have held
  every later record for good. Until 1.17 the notice voided every lookup under way and nothing asked
  again, so Settings went on saying "This iPhone is verified", with no Verify button, while another account was signed in. The answer
  is applied as every lookup's is; so another account is noted, and records are held (section 4), from that answer on and not from the
  next upload's. A failure goes on no record for the sweep. **Not taken:** the sweep and Home's owed pull with it. They would change when
  uploads start, while armed too, and wait for 1.18.
- Tests: `Item278ReviewTests`.

## Amendment (2026-12-22, 1.17): another account, said and recorded

BACKLOG item 290's number 24 (the developer, 2026-12-22). Whoever has Malinois's PIN and the
iPhone's passcode could verify another iCloud account, and the evidence went there from then on without a trace; and while another account
was signed in, Home and the arming list said "Verify iCloud access in Settings", which leads the owner to do that very thing. Now:

- **An entry:** a verification that changes the verified account writes "iCloud access verified for another iCloud account than before:
  new events and alerts go there". Home counts it as new (ADR 0018). It is bound as any entry made then, so it goes to the account
  verified now: whoever did it knows it already. The first verification, and the same account again, write none.
  It is written once the grant is saved, before iCloud is asked again. With iCloud backup off, when nothing new goes there, it ends
  after "than before".
- **Words of their own** on Home and in the arming list, and for a test alert, while iCloud names another account than the verified one
  and iOS has an account: that this is so, with one's own account as the first way out. Signed out since, or never verified, the words
  are as before.
- **(Amended 2026-12-23, the developer)** Home goes on saying it while iOS calls the account temporarily unavailable, or can't say:
  only no account, or a restricted one, ends it. The arming list has a line of its own on such a state, which stands there alone.
- **(Amended 2026-12-23, the developer)** Settings' iCloud row says "Another account", in amber, whatever is switched on, as Home
  does. Where two things are wrong, Home's order holds: with backup on, what iOS says of the account comes first, as Home's iCloud row
  stands above that line; with backup off, where Home has that line alone, the other account does.

Settings' own page says "Cloud access paused" and offers Verify in this case, under the sentence on the other account. Since 2026-12-23 that
sentence goes by the same fact as the row and Home: it is there from Malinois's start on, before iCloud names the account again; it is
not there while iOS has no account, or a restricted one; and a verification that did not go through is said after it, not in its place. Tests: `Item290AfterSettingsTests`, `Item140HomePauseTests`,
`Item278SettingsRowsTests`, `Item278ReviewTests`.

## Amendment (2026-12-22, 1.17): a restored log says so

BACKLOG item 290's number 31 (the developer, 2026-12-22). A restore from a backup puts an earlier event
log in place of the one that was there, which can hide what happened since. The bindings' one-time rebuild already ran then, since the
backup leaves this file out, and said nothing. Now, where Malinois can tell that this happened, the rebuild writes one entry: "This event log may come from a backup: events recorded after Dec 14, 2026 at 2:15 PM may
be missing", with the time of the newest record it held. Home counts it as new (ADR 0018). "May", for iCloud can bring the later records back,
and a move to a new iPhone looks the same. It is written only once the rebuild is saved. **Limit:** Malinois can't tell every restore, so a
log without this entry can still be an older one. Test: `Item290AfterSettingsTests`.
Since 1.18 the entry is also written where the restored log holds only other devices' copies, with the time of the newest of them (`Item290SmallICloudTests`).
