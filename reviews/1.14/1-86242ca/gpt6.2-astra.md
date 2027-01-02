What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# GPT-6.2-astra — 2026-11-17 — independent review of Malinois 1.14 (92), `86242ca`

**Tests run.** Six new XCTest probes in a scratch copy, on a dedicated iPhone 17 Pro simulator running iOS 27.0. Both runs used `xcodebuild -scheme Malinois` with individual `-only-testing` selections. The assertions describe the behavior of this snapshot, so a passing probe confirms the finding. The test names appear with the findings below.

```text
Journal, backup eligibility, signed export
Executed 3 tests, with 0 failures (0 unexpected) in 0.923 (0.926) seconds
** TEST SUCCEEDED **

Share caption, disarm alert retry, backup through the CloudKit writer
Executed 3 tests, with 0 failures (0 unexpected) in 0.345 (0.348) seconds
** TEST SUCCEEDED **
```

An intermediate build of the second group stopped before running tests. I added a missing `@MainActor` annotation to my scratch test and reran it. The full-suite pass of 2,601 tests is the result supplied with the snapshot. I granted the simulator no permissions and deleted it after testing.

## 1. For the owner

**Hold 1.14 before TestFlight.** I would fix the first four issues before giving anyone this build to rely on. I would also correct the Share caption in this build. The public wording can be updated before release.

1. **Sharing one entry can give someone private details about a different occasion.** I shared a PIN-change entry made after a normal disarm. Its signed evidence also disclosed when the earlier watch started, that motion sensing had stalled, when the watch ended, and that backup was later switched off. The PIN itself was never in the test. Limit the shared history to the session the chosen entry actually belongs to.
2. **The last event can disappear with no warning.** If the phone's temporary event journal holds the only copy and the last completed entry is damaged, the app recovers the earlier events and Home looks normal. Keep the damaged bytes and show the warning Home already has for an incomplete recovery.
3. **Turning backup back on can upload an entry made while it was off.** This happened with an interrupted arming countdown on a phone that started the app while locked. Make recovery read the owner's saved backup choice before deciding where that entry can go.
4. **A disarm can reach the iCloud log while the owner's other devices get no alert.** If the first iCloud write succeeds and the second fails, pressing Retry can leave the alert unsent even after the connection works. Track the alert separately until iCloud accepts it.
5. **The caption sent to someone else can call the owner's own touch tampering.** The phone labels the touch “You (disarm)” after the right PIN is entered. The recipient gets a different account. Have Share describe the touch and the successful PIN entry together.

## 2. Findings

### gpt6.2-astra-1 — Critical — VERIFIED — Sharing a disarmed status entry discloses an earlier session and later settings changes

**Situation and evidence.** The owner finishes a watch, changes the PIN and later disables backup. They send the PIN-change entry to building security to document when the code was changed. The event screen offers Share on this entry and supplies the whole log to the exporter (`Malinois/Views/EventDetailView.swift:91–100,148–155`). The exporter looks backward for the latest arm, even across a clean disarm. It then looks *forward from the selected entry* for a disarm or the next arm. Matching status and interruption records are disclosed as readable signed statements (`Malinois/Services/EvidenceExporter.swift:109–115,166–190`). Critical applies because a recipient chosen for one entry receives private records outside its session. The demonstrated disclosure was of status records and their times.

**Probe.** `Item90ExportTests/testReviewShareAfterCleanDisarm` signed five records in order: arm, motion stalled, disarm, PIN changed, backup off. It exported the fourth through the production exporter and read the written bundle with the verifier library using the test attestation root. The verifier reported zero problems and decoded all five record IDs from full statements. The existing session-window test includes an after-disarm entry but selects an in-session event, the arm or the disarm (`MalinoisTests/Item90ExportTests.swift:314–333`).

**Fix before TestFlight.** Check the nearest preceding arm **or disarm**. When a clean disarm precedes the selected entry more recently than an arm, disclose just the selected event's revisions and the required signature bookkeeping. Treat a selected disarm as the end of its own session. Keep the existing in-session cases and assert that the example above reveals just the PIN-change record in full.

### gpt6.2-astra-2 — Critical — VERIFIED — Recovery silently drops a damaged, completed final journal record

**Situation and evidence.** A motion event reaches the journal. The app ends before the main log, signer or cloud has a copy. If the final record is damaged but its terminating newline survives, recovery omits the event without raising the journal warning. The writer ends every complete entry with a newline. The reader silently drops undecodable rows, and the warning check drops the last nonempty row from consideration regardless of its terminator (`Malinois/Services/EventStore.swift:1905–1923,1953–1979`). Home relies on that flag (`Malinois/Views/HomeView.swift:600–606`). A later checkpoint rebuilds the journal from decodable records or removes it when none remain, discarding the original damaged bytes (`Malinois/Services/EventStore.swift:2098–2117`). The Critical consequence requires the journal to hold the only copy. The test introduced damage deliberately and establishes how recovery responds to it.

**Probe.** `Item247RoundCTests/testReviewCompletedDamagedJournalRecord` started with an empty main log and two real journal-encoded motion records. It changed one byte in the second while preserving the final newline. The first event returned, the second was absent, the warning flag was false, and Home omitted the warning. Existing tests cover a bad *middle* record and a genuinely unfinished last record (`MalinoisTests/Item247RoundCTests.swift:495–524`).

**Fix before TestFlight.** Exempt only an unterminated trailing fragment from the existing warning. If a newline-terminated record fails to decode, raise the warning and preserve its original bytes before any checkpoint replaces the journal. Keep recovery of the healthy records and the existing behavior for an interrupted append.

### gpt6.2-astra-3 — High — VERIFIED — Unlock timing defeats the permanent backup-off choice for a recovered entry

**Situation and evidence.** A Pro owner with a verified iCloud account turns off backup. An arming countdown is interrupted. On a subsequent locked launch the app waits for unlock. Recovery and settings each schedule their own unlock callback. Once the files are readable, recovery can run first and write `armingInterrupted` before the saved backup choice has loaded (`Malinois/Services/MonitoringEngine.swift:512–539,798–809,921–945`, `Malinois/Services/ProtectedFile.swift:103–111`, `Malinois/Models/AppSettings.swift:513–547`). Foreground activation can also invoke recovery directly (`Malinois/Services/MonitoringEngine+Screen.swift:62–70`).

At creation, an unresolved setting makes `cloudBackupKnownOff` false. The row misses both protections it would normally receive: the store's `keptLocal` flag and the enrollment's permanent hold against uploading it. Once backup is turned back on, the pending upload pass can send it to the owner's previously verified account (`Malinois/Models/AppSettings.swift:577–583`, `Malinois/Services/EventStore.swift:364–366`, `Malinois/Services/CloudEnrollment.swift:235–259`, `Malinois/Services/MonitoringCloudCoordinator+Backup.swift:26–36,46–69`).

**Probes.** `Item250RoundD4Tests/testReviewBackupOffAtRecovery` saved backup off, made the settings and enrollment files unreadable for launch, restored readability, then delivered recovery before settings resolution. Once settings loaded, uploading was blocked. After turning backup on, both authorization checks succeeded and the pending pass offered the exact interruption ID. `Item250RoundD4Tests/testReviewBackupOffAtRecoveryThroughCloudWriter` repeated that order through the real upload code and observed its `state-v2-<ID>` record at the substituted CloudKit save call. The probes establish release of this status entry after re-enabling backup. They used a simulated account and sent no data to Apple.

**Fix before TestFlight.** Defer the recovery write and consumption of its recovery marker until the saved settings resolve. Preserve the event time across that wait. Exercise both callback orders with backup saved off and on. In the off case, turning backup on later must never submit the old interruption ID.

### gpt6.2-astra-4 — High — VERIFIED — A missed fresh disarm signal falls out of Retry after the audit record succeeds

**Situation and evidence.** Someone disarms the phone with the PIN. The owner is relying on a different iCloud device for the alert. CloudKit accepts the disarm audit record, then the separate alert-producing write fails. Its failure is logged, the event shows as synced, and future passes skip it. The source explicitly treats the alert as a courtesy and identifies this gap (`Malinois/Services/CloudExfiltrator.swift:1115–1139`). Keeping the audit success is appropriate. The separate failure matters because the owner can miss the end of protection even when Retry works again. The special recovery for a backlog applies only to late disarms in the current pass (`Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:151–159`, `Malinois/Services/MonitoringCloudCoordinator+PendingSweep.swift:104–118,245–249,292–305`). A device that later fetches the log can still see the audit. The paired watch has a separate direct route.

**Probe.** `Item187ReviewTests/testReviewRecentDisarmSignalAfterConnectionReturns` queued a fresh disarm, accepted the audit save and rejected only its `disarm-v2-<ID>` record. The alert had been attempted and the event became synced. The probe then allowed every save, invoked `retryPendingSync()` and observed zero new attempts for that alert ID.

**Fix before TestFlight.** Persist the outstanding signal independently of the audit's sync status. Reuse its existing deterministic ID, recheck the account and applicable backup policy on retry, and retain the existing one-alert rule for a late backlog. Clear the obligation when the signal is saved. A successful CloudKit save still cannot attest that a receiving device displayed a notification.

### gpt6.2-astra-5 — Medium — VERIFIED — The shared caption drops the correct-PIN context

**Situation and evidence.** During disarm the owner touches the phone while the PIN pad is open, then enters the correct PIN. The engine marks the affected captures and updates their cloud copies (`Malinois/Services/MonitoringEngine.swift:1794–1801`). The event list displays “You (disarm)” (`Malinois/Views/EventLogView.swift:297–305`). The caption builder checks for a status entry or interruption, then calls every remaining event tampering without consulting `ownerAttributed` (`Malinois/Models/Event.swift:59–62,261–270`). The share sheet supplies this sentence even when the destination takes only text (`Malinois/Views/EventDetailView.swift:118–141`).

**Probe.** `Item124ReviewTests/testReviewShareAfterOwnerDisarm` applied the production store's attribution step to a touch event and checked the text item supplied to the share sheet. With `ownerAttributed == true`, it read “Malinois detected tampering on [date] - Touch triggered.” Someone receiving that message has no indication that the correct PIN followed.

**Fix in 1.14.** When `ownerAttributed == true`, put the observed sequence in the caption, for example “Touch detected while the disarm pad was open. The correct PIN was then entered.” Keep any recording duration and the actual sensor or wrong-PIN details. This wording also works if another person knew the PIN.

## 3. Wrong claims in the documents

| Where | Problem with the current claim | Wording I would use |
|---|---|---|
| `SECURITY.md:325–342` | “The armed session around it” and the forced-restart example leave a reader expecting unrelated history to stay private after a clean disarm. Finding 1 demonstrates disclosure in ordinary disarmed use. | For this snapshot: “Sharing a status entry made while disarmed can include status entries from the previous completed watch and later settings changes.” After the fix: “An entry made after a clean disarm shares no other session's status entries.” |
| `store/PRIVACY_POLICY.md:89–96` and `Malinois/Views/SettingsView.swift:20` | Both promise that events recorded with backup off stay local for good. Finding 3 demonstrates an exception. | I would keep the permanent privacy promise and fix the code before distribution. If this snapshot is distributed as-is, add “A countdown interruption recovered at the first unlock can upload if you later turn backup on.” |
| `_PUBLIC_README.md:37`, `store/PRIVACY_POLICY.md:99–101`, `README.md:478–485` | The public descriptions promise the disarm alert. The technical account describes the signal write. Finding 4 can prevent the signal from ever reaching iCloud, before Apple's notification delivery even begins. | “With Pro, backup and cross-device alerts enabled, Malinois attempts to notify your other devices through iCloud. A disarm can appear in the log even if its alert never arrives.” Keep the paired-watch route described separately. |
| `_PUBLIC_README.md:44` | The inference that an interruption or wrong PIN “means someone tried” overstates what either record proves. An app crash or empty battery can cause an interruption. The owner's own typo during a successful disarm is explicitly supported (`Malinois/Models/Event.swift:64–68,968–976`, `README.md:219–226`). | “Investigate any disarm you don't recognize. ‘Monitoring interrupted’ means protection stopped unexpectedly. A wrong PIN means an incorrect code was entered. Check the time and nearby events for context.” |

## 4. Where I looked and what the checks establish

- **Evidence integrity.** I followed the selected record from Share through signing, bundle assembly and the verifier's disclosure of readable statements. The exporter compares the selected record's facts and attachment list with its latest signature, then rechecks copied attachment bytes (`Malinois/Services/EvidenceExporter.swift:66–74,130–149,158–163`). These checks serve a different purpose from deciding which private records the recipient should see. The export probe used the verification library and a fixture root. Production App Attest, a physical Secure Enclave and the standalone Mac command were outside that test.
- **First-hand versus copied records.** The event store permits a cloud copy to supersede another cloud copy and explicitly preserves first-hand records in that decision (`Malinois/Services/EventStore.swift:446–455`). The direct watch relay filters mirrored events and suppresses historical log reloads before sending alerts (`Malinois/Services/WatchAlertRelay.swift:27–35,80–95`). I found those protections sound in the paths read.
- **Coverage gap.** The adjacent tests include the right ingredients individually: a disarmed status row, a damaged journal row, a late disarm signal and protected files awaiting unlock. Selecting the disarmed row itself, completing the damaged last row, failing the fresh signal's second write and reversing the two unlock callbacks produce different owner-visible results. Those exact cases make inexpensive regression tests.
- **Limits.** I exercised application code at the share-sheet, store, coordinator and CloudKit-save boundaries. I did not measure how often physical devices deliver the two unlock callbacks in either order. Live iCloud, push delivery, watch haptics, physical tripwires, PIN/Guided Access resistance on hardware and App Review acceptance remain unverified in this review. The supplied snapshot is a development build.
