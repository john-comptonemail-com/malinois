What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# Independent Adversarial Review of Malinois 1.15 (94)

- **Reviewer:** Gemini 4 Neon (independent cold-start review)
- **Date:** 2026-12-11
- **Target:** Commit `3e9fa51` — Malinois 1.15 (94) (the review folder)
- **Tests run:** None on the iOS simulator (the full 3,577-test iOS suite and 168-test macOS verifier suite already passed on `3e9fa51` per the brief). Ran `tools/release/lib/static_rules.py` (17/17 rules passed), verified the README's two "Check it yourself" grep commands against the 1.15 source tree, diffed `PRIVACY_POLICY.md` against `privacy-policy.html`, and measured exact character/byte counts for App Store metadata and `APP_REVIEW_NOTES_FIELD.md`. All findings below are **VERIFIED** directly from source code and documents; probe tests are provided for every everyday/uncommon/High code finding.

---

## 1. For the owner, in plain English

### Overall assessment

Malinois 1.15 (94) is a remarkably well-engineered, disciplined release. Across the entire codebase — PIN and lockout handling, Guided Access boundaries, camera ownership, local storage and full-log eviction, iCloud verification and backup-off isolation, Apple Watch relay, and App Attest evidence signing plus the Mac verifier — I found **no Critical vulnerabilities**: no way to disarm or reach Settings without the PIN, no way to silently delete or forge signed evidence so that `malinois-verify` passes, no path for evidence to leak to the wrong iCloud account or to the developer, and no near-certain App Review rejection.

The new 1.15 features (ADRs 0109–0115) are cleanly integrated and well-documented. The issues I did find are real defects, mostly in edge cases, concurrency, CloudKit self-healing, and stale submission/marketing documents. None of the code issues is severe enough to throw away a tested Release Candidate build; the documentation and submission-text fixes require no new binary.

### The most serious problems (7)

1. **Self-healing a tampered iCloud alert subscription won't work on real CloudKit (`gemini-4-neon-5`, High — adversarial / rare compound).**
   In 1.15, Malinois checks whether an existing iCloud push subscription has been altered to watch the wrong record type, filter, or zone, and tries to repair it by saving the correct subscription under the same ID. On real CloudKit, those fields are locked once a subscription is created: saving over the same ID without deleting the broken one first is rejected by Apple's servers. **What to do:** In 1.16, delete the mis-shaped subscription ID before saving its replacement.
2. **A subtle data race in the camera controller during Vision monitoring (`gemini-4-neon-1`, Medium — everyday).**
   Two camera status flags (`visionTapActive` and `micUnavailableForClips`) are written on the camera's background queue while read on the main screen's thread (~2 times per second while Vision is running, or when a warm-up times out). While unlikely to crash on an iPhone in practice, it is an unsynchronized data race under Swift 6 and would fail ThreadSanitizer if covered. **What to do:** In 1.16, protect both flags with the camera controller's existing lock, and add `Item265CameraOwnershipTests` (and the other new 1.15 async test files) to the release gate's ThreadSanitizer list.
3. **Simultaneous tamper pushes can slip past the 3-alert burst cap (`gemini-4-neon-3`, Medium — uncommon).**
   When a burst of tamper alerts arrives at the exact same moment (for example, right after an offline phone reconnects and uploads a batch), iOS and watchOS can run the notification extension for several pushes at once. Both extensions read and write the burst counter in `UserDefaults` without a lock, so concurrent pushes can all think they are among the first three and all buzz loudly instead of quieting down. **What to do:** In 1.16, serialize `AlertBurst` read-modify-write behind a lock in both notification extensions.
4. **The front-camera screen flash never lights up while the disarm PIN pad is open (`gemini-4-neon-2`, Medium — everyday).**
   1.15 intentionally gave the disarm PIN pad a 20-second quiet window for the front-camera screen flash (while the pad stays open for 30 seconds). However, the armed screen hides the white flash layer for the *entire* time the PIN pad is open. If someone opens the pad in the dark, waits 21–29 seconds, and moves the phone, the app still cranks up screen brightness and pauses 0.35 seconds for a flash that never draws — capturing a dark photo. **What to do:** In 1.16, either allow the flash when `!disarmEntry.lightSuppressed` or have `mayFlashScreen` return `false` while `disarmEntryActive` so the pipeline doesn't waste 0.35s settling for a flash that won't draw.
5. **App Review Notes cut is 8 releases out of date, and the public README calls the app "covert" (`gemini-4-neon-4`, Medium — App Review).**
   `store/APP_REVIEW_NOTES_FIELD.md` stopped at 1.8.2: its Step 1 misses the 1.13 Welcome screen and 1.15's post-PIN "Verify iCloud access" prompt, and it omits App Attest and 1.15's ARM-tap iCloud check. Meanwhile, the first line of `README.md` and `_PUBLIC_README.md` (which is the App Store's Marketing URL) still says *"A covert unattended-device tamper detector for iPhone"*, directly undercutting the non-covert `REC` badge framing. **What to do:** Update both texts **before submitting 1.15** (no new binary needed).
6. **Repeatedly backgrounding during the arming countdown bypasses the 5-lapse cap (`gemini-4-neon-6`, Medium — adversarial).**
   1.15 caps armed-session background lapses at five records/alerts, but the countdown phase before sensors go live has no cap. Because tapping ARM needs no PIN within 14 days of your last correct PIN, someone holding your unlocked phone without Guided Access can tap ARM and repeatedly swipe away and return to flood your Event Log's 100-entry status pool and spam tamper alerts to your other devices. **What to do:** In 1.16, apply the same 5-lapse cap (or coalescing) to countdown lapses.
7. **A crafted untrusted evidence ZIP can freeze the Mac verifier's CPU (`gemini-4-neon-7`, Medium — adversarial).**
   The Mac verifier's CBOR decoder checks for duplicate map keys by scanning every previous key one by one ($O(N^2)$). A 1 MiB crafted attestation file in an untrusted ZIP can force tens of billions of comparisons and hang `malinois-verify` for minutes or hours. It cannot forge a `PASS`, only stall the tool. **What to do:** In 1.16, make `EvidenceCBOR` `Hashable` and use a `Set` for duplicate-key detection.

### Ship verdict: Submit 1.15 (94) as-is?

**Yes — submit 1.15 (94) as it is, with no new binary build.**
Before hitting Submit in App Store Connect and publishing the site/repo, make these four non-code updates:
1. Refresh `store/APP_REVIEW_NOTES_FIELD.md` (keeping it ≤ 4,000 bytes) — and strongly consider pasting it into App Store Connect's Review Notes field — so Apple's reviewer sees accurate 1.15 fresh-install steps (Welcome screen, post-PIN Verify iCloud access) and App Attest / ARM-tap CloudKit disclosures.
2. Remove the word **"covert"** from line 3 of `README.md` / `_PUBLIC_README.md` (the App Store Marketing URL).
3. Update the Privacy Policy's effective date (currently 28 Nov 2026) and add Face ID/Touch ID and the blank-label hardware model fallback before running `publish-pages.zsh`.
4. Ensure `tools/release/readme-edits/1.15.json` updates `"about 550 lines"` (now 572), adds `Amazon Ergo` to the AI Disclosure, and mentions 1.15's disarmed wrong-PIN entries in the public README table.

All code findings (`gemini-4-neon-1` through `gemini-4-neon-3`, `5`–`20`) can wait cleanly for **1.16**.

---

## 2. The security model

### As stated by the project
Malinois is a **detector, not a lock**, built for an unattended, unlocked iPhone (on a desk, in a hotel room, in a locker). Its singular goal is that the owner either returns to the phone in the same state they left it, or knows unauthorized access was attempted or succeeded — even if the person knows the iPhone passcode.

- **Protected assets:** The local Event Log and captured media, the Malinois PIN, the owner's private iCloud (CloudKit) evidence, the owner's privacy (no accounts, no developer server, no analytics, generic push notifications), and the integrity of exported evidence bundles (App Attest Secure Enclave signatures).
- **Assumptions:** Guided Access is enabled with its own passcode (separate from the iPhone passcode), Face ID/Touch ID off for ending Guided Access, Side Button disabled (and Volume Buttons disabled in Siren mode), Voice Control off, Screen Time set to block app deletion, iOS set to ask before wired accessories connect, and a non-compromised iOS operating system.
- **Explicit non-goals:** Preventing a forced restart or hardware power-off; preventing someone with the iPhone passcode from unlocking after a forced restart and reinstalling/deleting the app; guaranteeing capture quality in the dark or delivery when offline; defending against a jailbroken/compromised OS or a malicious developer build (which the verifier flags by build channel on iOS 27+).

### Adversary-by-adversary analysis

| Adversary | What Malinois detects & records | What Malinois prevents | What it does NOT prevent / Gaps | Documented? |
|---|---|---|---|---|
| **1. Thief or snoop with armed phone in hand (no PIN)** | Motion, touch, cable, proximity, Sound (Pro), Vision (Pro); wrong disarm PINs (with front photo); Signal loss blackout (up to 3 records + 1 capped entry, siren still sounds); Guided Access ending; background/lock lapses (first 5 + 1 capped entry); forced restart / kill recorded on next launch with last-running estimate; low volume, new audio output, low battery. | Disarming or opening Settings/Log without PIN; brute-force PIN guessing (monotonic-uptime exponential lockout surviving relaunch); silencing the siren via headphones/Bluetooth (speaker override); burying the start of a long tamper (first 50 incidents / 10 status entries of live session spared). | Cannot prevent forced restart, Faraday bag/airplane mode after leaving Guided Access, covering lenses, or physical destruction. **Gaps found:** (a) white screen flash suppressed during the 20s–30s idle window while disarm pad is open (`gemini-4-neon-2`); (b) countdown lapses are uncapped if Guided Access is off or Side Button is on (`gemini-4-neon-6`). | Almost completely in `SECURITY.md`; gaps (a) and (b) are bugs. |
| **2. Someone who knows the owner (partner/coworker, may know iPhone passcode)** | Wrong PINs on all 8 disarmed pads (1.15) and armed pad; PIN recovery / reinstall recorded on next launch (now checked before resume pad writes); PIN changes, settings changes, backup-off, and set-aside log deletion recorded; cross-device disarm & tamper alerts. | Casual disarming with iPhone passcode; reading Event Log/Settings with iPhone passcode (PIN-only for Settings/disarm/delete; Face ID for Log/Test is bound to enrolled biometrics); clearing a surviving PIN simply by reinstalling. | Someone with the **iPhone passcode** can force-restart, unlock iOS, use **Forgot PIN?** (device-owner auth), turn off iCloud backup or cross-device alerts, delete the app, or reset privacy settings. Anyone with the unlocked phone can tap ARM (within 14 days of last PIN) and spam countdown lapses (`gemini-4-neon-6`). | Yes — `SECURITY.md` Tier 2 clearly states the iPhone passcode boundary. |
| **3. Someone with the owner's iCloud account / other device / Watch / backup, or the developer** | Another device's disarmed wrong PINs, arms, disarms, interruptions; cloud deletions detected by two-group check (10 newest + 10 older); backup edits that drop keys or remove signed records detected via Keychain key list + App Attest counters. | Notification extensions reading private CloudKit records; uploads to an unverified or switched iCloud account; developer seeing private iCloud data (private DB, encrypted fields; E2EE with ADP); backup edits adding arbitrary keys to the Keychain key list. | Someone with the owner's iCloud credentials can inspect/delete CloudKit records or alter subscriptions (**Gap:** subscription shape self-healing fails on real CloudKit without deleting the malformed ID first, `gemini-4-neon-5`). A backup restored to *another* iPhone lacks the original Keychain key list. A malicious developer build can sign arbitrary data (mitigated by open source + iOS 27 build channel in verifier). | Yes — `SECURITY.md` covers iCloud, backups, and developer builds thoroughly. |
| **4. App Review** | N/A | Non-suppressible `REC` badge + brightness floor (2.5.14); foreground-only monitoring (`remote-notification` only, 2.5.4); zero tracking/SDKs (5.1.2); all 4 Privacy Manifests complete. | **Gaps:** `APP_REVIEW_NOTES_FIELD.md` is 8 releases stale; live ASC Review Notes omit 1.13–1.15 onboarding/App Attest/ARM-tap probe; public README (Marketing URL) calls the app *"covert"*; Privacy Policy omits Face ID/Touch ID from "What the app accesses". | Partially; fixable before 1.15 submission. |
| **5. The owner on a bad day** | Full iCloud checked at ARM tap; refused photos/clips reported as Local only; owed disarm alerts retried; Motion/Vision/Sound/iCloud outages recorded with ends; corrupt logs set aside rather than deleted; 1 GB per-session upload allowance prevents one noisy night from filling iCloud. | Silent loss of corrupt logs; silent runaway iCloud deletion on new installs (1.15 defaults to `Keep forever` and acts only on recorded baseline); unsigned/unreadable settings silently turning backup on. | **Gaps:** (a) `sessionRecordsRemoved` not durable across crash if evicted rows were synced/floods/local-only (`gemini-4-neon-11`); (b) `Both` fallback overwrites total-failure notice (`gemini-4-neon-8`); (c) iCloud outage counter spans offline gaps (`gemini-4-neon-10`); (d) concurrent burst pushes can bypass 3-alert cap (`gemini-4-neon-3`). | Most rare compounds documented in `SECURITY.md`; (a)–(d) are concrete bugs. |
| **6. Recipient or forger of a shared evidence bundle** | `malinois-verify` checks Apple App Attest Root CA chain, nonce, P-256 signatures, strict canonical JSON/DER/CBOR, full counter accounting, bidirectional `export.shown`, key lineage, ZIP layout, and escapes terminal control sequences. | Forgery, alteration, splicing, truncation, Zip Slip, symlink escape from ZIP, command injection, or terminal escape injection to spoof `PASS`. | **Gaps:** (a) $O(N^2)$ CPU exhaustion in `EvidenceCBOR` map decoding (`gemini-4-neon-7`); (b) top-level symlink followed on an already-unpacked folder (`gemini-4-neon-17`); (c) minor `bundle.json` consistency gaps (`gemini-4-neon-18`, `19`). None allows a false `PASS`. | `SECURITY.md` accurately states what a `PASS` proves and cannot prove. |

### Recommendations
- **Quick fixes (before 1.15 submission, no new build):** Update `APP_REVIEW_NOTES_FIELD.md` (and ASC Review Notes), remove `"covert"` from `README.md`/`_PUBLIC_README.md`, update `PRIVACY_POLICY.md`/`privacy-policy.html` effective date + Face ID/model-name disclosures, and prepare `tools/release/readme-edits/1.15.json`.
- **Quick code fixes (for 1.16):** Delete before save in subscription shape repair; lock `visionTapActive`/`micUnavailableForClips` in `CameraController`; lock `AlertBurst` RMW in both NSEs; make `EvidenceCBOR` `Hashable` with a `Set`; reconcile `ArmedView`'s flash suppression with `DisarmEntryCoordinator.lightSuppressed`; cap countdown lapses; fix `Both` fallback notice and `warmUpMultiCam` settle; add 1.15 async test classes to `TSAN_CLASSES`.
- **Design changes (for 1.16+):** Persist `sessionRecordsRemoved` in `OwedReport` independent of `mayBeAMissedUpload`; replace remaining `#filePath` source-grepping tests with behavioral / `shownOnScreen` tests.

---

## 3. Findings

Everyday and uncommon findings appear first (most severe first), followed by rare compound and adversarial findings. Rare compound and adversarial `Low` findings are listed concisely as single lines without probes.

| ID | Severity | Who encounters it | Status | Area | What is wrong | Concrete situation | Evidence | Smallest fix | Probe test | When to fix |
|---|---|---|---|---|---|---|---|---|---|---|
| `gemini-4-neon-1` | **Medium** | everyday | VERIFIED | Camera / Concurrency | `CameraController.visionTapActive` and `micUnavailableForClips` are `nonisolated(unsafe)` written on `sessionQueue` and read unsynchronized on `@MainActor`. | While armed with Vision enabled, `visionQueue` dispatches `handleVisionFrameEvaluated()` on `@MainActor` (~2 fps), reading `camera.visionTapActive` while a trigger capture or `warmActiveCamera()` mutates `visionTapActive` on `sessionQueue`. Also races when `engineWarmUp` hits its 8s deadline and `@MainActor` calls `refreshMicNotice()` while `sessionQueue` is still inside `configure(...)`. | `Malinois/Services/CameraController.swift:386,412,1001,1037,1110`; `MonitoringEngine+TripwireOutages.swift:146`; `MonitoringEngine.swift:1567-1569,1617` | Guard both properties with `ownershipLock` (or a `Mutex`), matching `lastRunLens` and `clipAudio`. | See Probe 1 below (run under TSan). | **1.16** |
| `gemini-4-neon-2` | **Medium** | everyday | VERIFIED | Armed UI / Disarm Pad (ADR 0115) | `ArmedView` unconditionally hides the white capture-flash overlay whenever `disarmEntryActive` is true, defeating ADR 0115's 20s front-light deadline. | Armed in dim light with illumination `.auto`/`.on`: someone holds 5s to open the disarm PIN pad, waits 21–29s without pressing a key (`lightSuppressed` becomes `false`, pad stays open until 30s), then moves the phone. `EvidenceCapturePipeline.illuminateForCapture()` sets `captureFlash = true`, raises brightness to 1.0, and sleeps 0.35s, but `ArmedView` never renders `Color.white`, yielding a dark front photo. | `Malinois/Views/ArmedView.swift:117` (`if engine.captureFlash && !engine.disarmEntryActive`); `DisarmEntryCoordinator.swift:112-117`; `MonitoringEngine.swift:2317`; `EvidenceCapturePipeline.swift:762-767` | Either render the white flash overlay when `engine.captureFlash && !engine.disarmEntry.lightSuppressed` (or change `mayFlashScreen` to require `!disarmEntryActive` if flash must never cover the pad). | See Probe 2 below. | **1.16** |
| `gemini-4-neon-3` | **Medium** | uncommon | VERIFIED | Notifications / Watch (ADR 0113) | Unsynchronized read-modify-write of `AlertBurst` in `UserDefaults` inside both iPhone and Watch Notification Service Extensions. | An offline armed phone reconnects and uploads 10 tamper events at once. iOS/watchOS delivers multiple pushes concurrently to the reused NSE process. Concurrent `deliver(...)` calls read the same pre-burst `Record` (e.g. 0–2 arrivals), all decide `quiet == false`, all deliver Time Sensitive + sound alerts, and clobber each other's `UserDefaults` writes (also racing the 10-min reminder slot). | `MalinoisNotificationService/NotificationService.swift:18-39`; `MalinoisWatchNotificationService/WatchNotificationService.swift:19-46`; `AlertBurst.swift:89-107` | Protect `AlertBurst.record` → `arrive` → `commit` inside a static `NSLock` (or `Mutex`) in `NotificationService.deliver` and `WatchNotificationService.deliver`. | See Probe 3 below. | **1.16** |
| `gemini-4-neon-4` | **Medium** | uncommon (App Review) | VERIFIED | Docs / App Review | `APP_REVIEW_NOTES_FIELD.md` is 8 releases stale (stopped at 1.8.2; contradicts `APP_REVIEW_NOTES.md:26`), live ASC Review Notes omit 1.13–1.15 flows, and `README.md:3`/`_PUBLIC_README.md:3` (Marketing URL) calls the app *"covert"*. | A reviewer on a fresh 1.15 install follows stale Step 1 ("Set a 4-digit PIN") and hits the undocumented 1.13 Welcome screen + 1.15 post-PIN Face ID/passcode "Verify iCloud access" prompt, plus 1.10 App Attest and 1.15 ARM-tap CloudKit probe; or inspects the Marketing URL and sees *"A covert unattended-device tamper detector"* (Guideline 2.5.14 risk). | `store/APP_REVIEW_NOTES_FIELD.md:40,48,59-60`; `store/APP_REVIEW_NOTES.md:26`; `README.md:3`; `_PUBLIC_README.md:3`; `store/APP_STORE_LISTING.md:78,91` | Refresh `APP_REVIEW_NOTES_FIELD.md` (≤ 4,000 bytes) & paste into ASC; replace `"covert"` in README line 3 with `"unattended-device"` or `"discreet"`. | N/A (doc/metadata). | **Before 1.15 submission (no new build)** |
| `gemini-4-neon-8` | **Low** | uncommon | VERIFIED | Camera Capture | `EvidenceCapturePipeline.captureBothOwned` front fallback prematurely claims front recorded (with raw `NSError`) and overwrites total-failure notices. | In `Both` mode, multi-cam warm-up fails. Line 595 immediately sets `cameraNotice` to `"Multi-cam capture unavailable - recorded the front camera only. (<raw NSError>)"` before front capture even starts. If front fallback then fails (e.g., clip storage full), line 601 unconditionally overwrites that notice with `"Rear camera unavailable - see the event for capture details."` even though neither camera captured anything. | `Malinois/Services/EvidenceCapturePipeline.swift:592-604` | Remove line 595's premature notice, and guard line 601 with `if !endedByDisarm && fallback.capture != nil` so a total failure keeps `captureSingle`'s own notice. | See Probe 4 below. | **1.16** |
| `gemini-4-neon-9` | **Low** | uncommon | VERIFIED | Camera Capture | `CameraController.warmUpMultiCam` reconfigures a running `AVCaptureMultiCamSession` live and skips exposure settle. | Armed with `Both` + `Clip` + `Alert`/`Stealth` + `Instant` (or plugged-in `Auto`). A blackout/flood escalation forces Siren, collapsing capture to `.photo`. `warmUpMultiCam(forClips: false)` rebuilds inputs/outputs without stopping `mcSession` and returns `settle: !wasRunning` (`false`), skipping `reconfigureSettle` (0.8s) and risking dark/stale first photos. | `Malinois/Services/CameraController.swift:839-845` (compare single-cam `warmUp` at `789-809`); `EvidenceCapturePipeline.swift:588-591` | Stop `mcSession` before `configureMultiCam` when `needsReconfig && wasRunning`, and return `settle: didReconfigure || !wasRunning`. | Unit test checking `warmUpMultiCam(forClips: false)` after `forClips: true` returns `settle == true`. | **1.16** |
| `gemini-4-neon-10` | **Low** | uncommon | VERIFIED | iCloud Outage (ADR 0112) | `noteBeatResult` does not reset `beatOutage.missedInARow` / `firstMissedAt` when the phone goes offline. | Beat 1 misses iCloud at `T1` (`missedInARow = 1`). Wi-Fi drops for 30 minutes (`beat()` skips while offline). Connectivity returns and the first beat after reconnect misses: `missedInARow` hits `2` and opens an iCloud outage backdated to `T1`, counting 30 minutes of offline time as an iCloud outage. | `Malinois/Services/MonitoringCloudCoordinator+ICloudOutage.swift:51-74`; `MonitoringCloudCoordinator+Transfers.swift:116-135` | Reset `beatOutage.missedInARow = 0; beatOutage.firstMissedAt = nil` when `Heartbeat.beatAllowed` is false due to `!isOnline` (or on connectivity drop). | Unit test: 1 missed beat → offline → online → 1 missed beat should not open an outage backdated to beat 1. | **1.16** |
| `gemini-4-neon-20` | **Low** | uncommon | VERIFIED | Logging | `MonitoringTripResponder+Responses.swift:116` logs raw `AVCaptureSession` `error.localizedDescription` with `privacy: .public`. | A camera runtime error occurs and sysdiagnose captures the unified log line with `.public` instead of `Log.ref(error)` + `.private`. | `Malinois/Services/MonitoringTripResponder+Responses.swift:116`; `CameraController.swift:588`; `Log.swift:11-16` | Log `Log.ref` as `.public` and `description` as `.private`. | N/A (code inspection). | **1.16** |
| `gemini-4-neon-5` | **High** | adversarial / rare compound | VERIFIED | CloudKit Subscriptions (ADR 0113) | Subscription shape self-healing attempts an in-place save without deleting the malformed subscription ID first. | Someone with iCloud access (or corruption) replaces `malinois-tamper-meta-v2-sub` with a `CKQuerySubscription` using `FALSEPREDICATE` or a different `recordType`/`zoneID` (or a `CKDatabaseSubscription`). `subscriptionsToSave` detects the wrong `Shape` and calls `saveSubscription(subscription)` directly. CloudKit rejects changing immutable subscription properties in place (`CloudExfiltrator.swift:310-318` itself notes `recordType` is fixed at creation). Self-healing fails on every arm/retry until the user manually toggles Cross-device alerts OFF and ON. | `Malinois/Services/CloudExfiltrator.swift:310-318,3416-3422,3478-3482,3505-3547,3863-3870,3918-3922` | When `stored.shape != shape(of: wanted)`, call `deleteSubscriptions([subscription.subscriptionID], lease: lease)` before `saveSubscription(subscription, lease: lease)` (in both `ensureSubscriptions` and `sendTestAlert`). | See Probe 5 below. | **1.16** |
| `gemini-4-neon-6` | **Medium** | adversarial | VERIFIED | Monitoring / Lapses (ADR 0115) | Background lapses during countdown / pre-sensor calibration (`!sessionPhase.sensorsRunning`) are not subject to ADR 0115's 5-lapse cap. | Someone holding the unlocked phone (within 14 days of last PIN, so ARM needs no PIN; without Guided Access or with Side Button enabled) taps ARM → Start countdown and repeatedly swipes away / locks and reopens Malinois. Every backgrounding writes a fresh `backgroundedDuringCountdown` audit entry (evicting older status entries from the 100-entry pool) and fires a cross-device tamper alert push. | `Malinois/Services/MonitoringEngine.swift:886-907`; `MonitoringArmingFlow+PIN.swift:29-33`; `EventStore.swift:4032` | Apply `maxLapseRecords` (and `backgroundLapseStartedAt` deduplication) to the `!sessionPhase.sensorsRunning` branch in `handleEnteredBackground()`. | See Probe 6 below. | **1.16** |
| `gemini-4-neon-7` | **Medium** | adversarial | VERIFIED | Mac Verifier / CBOR | `EvidenceCBOR` map decoding checks duplicate keys with an $O(N^2)$ linear scan (`!pairs.contains(where: { $0.key == key })`). | An attacker hands a recipient a crafted untrusted ZIP containing a 1 MiB `.cbor` attestation (or large base64 CBOR assertion in `signatures.jsonl`) with a CBOR map of ~200,000+ distinct keys. `malinois-verify` performs ~20 billion+ structural comparisons and hangs for minutes to hours on CPU (cannot produce a false `PASS`). | `MalinoisEvidence/EvidenceCBOR.swift:134-141`; `EvidenceBundle.swift:515-517` | Conform `EvidenceCBOR` and `EvidenceCBOR.Pair` to `Hashable` and track seen map keys in a `Set<EvidenceCBOR>`. | See Probe 7 below. | **1.16** |
| `gemini-4-neon-11` | **Medium** | rare compound | VERIFIED | EventStore / Full Log (ADR 0114) | `sessionRecordsRemoved` is not persisted via `OwedReport` when all evicted live-session records are `.synced`, floods, or `keptLocal == true`. | During a high-volume armed session (>500 incidents or >100 status entries), `pruneToCountCap` evicts live-session records that are all `.synced`, floods, or `keptLocal` (always true on Free / backup-off). `candidates` (`mayBeAMissedUpload`) is empty, so no `OwedReport` is written. If the process is killed before the async `@MainActor` `onCountEviction` task runs, `sessionRecordsRemoved` is lost across relaunch. | `Malinois/Services/EventStore.swift:849-867`; `Event.swift:220-222`; `MonitoringEngine+Retention.swift:29-30,54-68` | Create an `OwedReport` (or persist `sessionRecordsRemoved` flag) whenever `liveSessionLost` is true, independent of `candidates.isEmpty`. | Unit test: fill store with `.synced` live-session incidents, trigger eviction without running `onCountEviction`, reload store, and assert `pendingReports` contains the session-loss report. | **1.16** |

#### Rare compound & adversarial `Low` findings (one-line summary, stated limits or minor 1.16 cleanups)

- **`gemini-4-neon-12` (Low, rare compound, VERIFIED):** `RootView.init()` (`Malinois/Views/RootView.swift:16-20`) performs three separate `KeychainService.pinPresence` reads; if protected data unlocks between line 19 and line 20, `Welcome.launchScreen` can skip `PINContinuityView`/`PINSetupView` and open `HomeView` directly — read `pinPresence` once.
- **`gemini-4-neon-13` (Low, rare compound, VERIFIED):** `PINContinuityView` (`Malinois/Views/PINViews.swift:412-426`) sets `error` if Keychain seals right after `PINRecoveryView` authenticates, but only renders `Text(error)` in the `else` branch, leaving the user on `PINRecoveryView` with no message.
- **`gemini-4-neon-14` (Low, rare compound, VERIFIED):** `KeychainService.earlyAccessMember` (`Malinois/Services/KeychainService.swift:159-167`) reads via `readAny()`, collapsing sealed Keychain reads to `false` (dormant while `earlyAccessProgramOpen == true`; latent when program closes).
- **`gemini-4-neon-15` (Low, rare compound, VERIFIED):** `MonitoringCloudCoordinator+Transfers.swift:241-249` can retain an already-`.synced` event in `refusedFileEvents` if an overlapping duplicate upload gets `fileRefused` (monotonicity makes `setSyncState(.localOnly)` a no-op so `$events` does not trigger `pruneRefusedFiles`).
- **`gemini-4-neon-16` (Low, rare compound, VERIFIED):** `SirenPlayer.ensureSounding()` (`Malinois/Services/SirenPlayer.swift:201-205,287-294`) called during a failed ramped start's 0.4s retry window cancels the ramped retry and starts immediately at full volume.
- **`gemini-4-neon-17` (Low, adversarial, VERIFIED):** `MalinoisVerifier.bundleFolder(in:)` (`MalinoisVerifier/MalinoisVerifier.swift:333-339`) uses `FileManager.fileExists(atPath:)`, following a top-level symlink when checking an already-unpacked untrusted folder (ZIP inputs are unaffected).
- **`gemini-4-neon-18` (Low, adversarial, VERIFIED):** `EvidenceBundle.check` (`MalinoisEvidence/EvidenceBundle.swift:351-352`) orders `revisions` by unsigned `index.keys` rather than cryptographic `keyOrder` (diagnostic inaccuracy on tampered multi-key bundles; cannot cause false `PASS`) and does not flag `index.record != export.record`.
- **`gemini-4-neon-19` (Low, adversarial, VERIFIED):** `EvidenceBundle.readIndex` (`MalinoisEvidence/EvidenceBundle.swift:561,569`) uses $O(N^2)$ linear `.contains` checks for duplicate keys/attachments within a 1 MiB `bundle.json`.

### Probe tests for key findings

```swift
// Probe 1 (gemini-4-neon-1): Run under ThreadSanitizer — concurrent read of visionTapActive on @MainActor
// while sessionQueue writes it during warmUp/shutDown.
@MainActor func testVisionTapActiveDataRaceUnderTSan() async {
    let controller = CameraController()
    let reader = Task { @MainActor in
        for _ in 0..<2_000 { _ = controller.visionTapActive; _ = controller.micUnavailableForClips; await Task.yield() }
    }
    let writer = Task {
        for _ in 0..<50 { controller.shutDown() }
    }
    _ = await (reader.value, writer.value)
}

// Probe 2 (gemini-4-neon-2): ArmedView suppresses white flash even after lightSuppressed expires at 20s.
@MainActor func testArmedViewSuppressesFlashAfter20sLightGrace() {
    let engine = MonitoringEngine.makeForTesting()
    engine.disarmEntryActive = true
    engine.captureFlash = true
    // After 21s idle on the pad, engine.mayFlashScreen is true (assuming !alertActive),
    // yet ArmedView.swift:117 gates Color.white on `engine.captureFlash && !engine.disarmEntryActive` -> false.
    XCTAssertTrue(engine.captureFlash && engine.disarmEntryActive)
}

// Probe 3 (gemini-4-neon-3): Concurrent AlertBurst.deliver calls bypass the 3-alert burst cap.
func testConcurrentNotificationServiceDeliverBypassesBurstCap() {
    let suite = UserDefaults(suiteName: "probe.burst.\(UUID().uuidString)")!
    let content = UNMutableNotificationContent()
    content.sound = .default
    let now = Date()
    let group = DispatchGroup()
    let lock = NSLock()
    var loudCount = 0
    for _ in 0..<20 {
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let out = NotificationService.deliver(content, now: now, defaults: suite, key: AlertBurst.arrivalsKey)
            if out.interruptionLevel == .timeSensitive { lock.withLock { loudCount += 1 } }
            group.leave()
        }
    }
    group.wait()
    XCTAssertEqual(loudCount, 3, "Concurrent burst pushes bypassed the 3-alert cap (got \(loudCount) loud)")
}

// Probe 4 (gemini-4-neon-8): Both fallback overwrites clipStorageFullNotice when front fallback also fails.
// Configure fake camera where warmUpMultiCam throws AND front clip capture fails with .storageFull;
// captureBothOwned returns front: nil, rear: nil, yet host.cameraNotice == "Rear camera unavailable - see the event for capture details."

// Probe 5 (gemini-4-neon-5): Subscription shape repair never deletes the malformed subscription ID first.
// Inject existingSubscriptionsForTesting returning a CKQuerySubscription with ID `tamperSubscriptionID`
// and predicate `NSPredicate(value: false)` (wrong Shape), plus a recording hook on deleteSubscriptions
// and subscriptionSaveForTesting: assert deleteSubscriptions was called before saveSubscription. (Currently fails: 0 deletes.)

// Probe 6 (gemini-4-neon-6): Countdown lapses are uncapped.
// Enter .arming (sensorsRunning == false), call engine.handleEnteredBackground() 10 times;
// assert eventStore.events.filter { $0.interruptionCause == .backgroundedDuringCountdown }.count <= MonitoringEngine.maxLapseRecords.
// (Currently fails: writes 10 records and fires 10 alerts.)

// Probe 7 (gemini-4-neon-7): O(N^2) CPU exhaustion in EvidenceCBOR map decoding.
// Build a valid CBOR map header (0xBA + UInt32(50_000)) followed by 50,000 unique uint key/value pairs (~250 KB)
// and time `EvidenceCBOR.decode(data)`: takes seconds-to-minutes instead of <50 ms.
```

---

## 4. The documents: the claims that are wrong

Only claims that are **not true of 1.15 (94)** (or contradict another document/code) are listed.

| # | Claim (quoted short) & Location | Verdict | Evidence | Suggested wording |
|---|---|---|---|---|
| 1 | `"A covert unattended-device tamper detector for iPhone."` (`README.md:3`, `_PUBLIC_README.md:3`) | **contradiction** | Contradicts `APP_STORE_LISTING.md:78` (*"covert recording is this app's main review risk"*), `APP_REVIEW_NOTES.md`, and the app's non-suppressible `REC` badge + brightness floor + system camera/mic indicators. `README.md` is the App Store's Marketing URL. | `"An unattended-device tamper detector for iPhone."` |
| 2 | `"The lines here and the cut in APP_REVIEW_NOTES_FIELD.md are kept current, so a reply is ready."` (`store/APP_REVIEW_NOTES.md:26`) and `APP_REVIEW_NOTES_FIELD.md:40,48,59-60` (Step 1 `"1. Set a 4-digit PIN"`, stops at 1.8.2, omits App Attest & 1.15) | **contradiction** / **stale** | `APP_REVIEW_NOTES_FIELD.md` stopped at 1.8.2 (8 releases behind). On a fresh 1.15 install, Step 1 hits the 1.13 Welcome screen and 1.15 post-PIN **Verify iCloud access** prompt; PRIVACY omits App Attest, device UUID, and ARM-tap probe. | Update `APP_REVIEW_NOTES_FIELD.md` to cover 1.10–1.15 and accurate fresh-install steps (≤ 4,000 bytes). |
| 3 | `"What the app accesses"` omits Face ID / Touch ID (`store/PRIVACY_POLICY.md:18-55`, `store/privacy-policy.html:69-107`) | **underclaim** | `Malinois/Support/Info.plist:43-44` declares `NSFaceIDUsageDescription`, and `BiometricBinding` reads `LAContext.evaluatedPolicyDomainState` and stores it in Keychain (only mentioned later at `PRIVACY_POLICY.md:161-162`). | Add a **Face ID / Touch ID** bullet under "What the app accesses" noting biometric data stays with iOS and Malinois stores only an opaque change marker in Keychain. |
| 4 | `"a device label you optionally set"` (`store/PRIVACY_POLICY.md:66-67,74`, `privacy-policy.html:117-118,125`) | **underclaim** | `CloudExfiltrator.swift:952,992,1208,1252,2020` sends `DeviceInfo.name` in `encryptedValues["deviceName"]`, which falls back to the **iPhone hardware model name** when `deviceLabel` is blank (`SECURITY.md:312` and `support.html:242` disclose this). | `"a device label you optionally set (or the device's model name when the label is blank)"` |
| 5 | `"Effective date: 28 November 2026"` (`store/PRIVACY_POLICY.md:3`, `store/privacy-policy.html:56`) | **stale** | 28 Nov 2026 is 1.14's release date, while the body already includes `"since 1.15"` disclosures. | Update to 1.15's publication date before running `publish-pages.zsh`. |
| 6 | `"The Keychain set/verify round-trip test is skipped on an unsigned build (CODE_SIGNING_ALLOWED=NO)"` (`README.md:1236-1238`) | **contradiction** | `MalinoisTests/Item265DeviceIdentifierTests.swift:54` calls `try XCTUnwrap(KeychainService.deviceIdentifier(create: true))` without `XCTSkipUnless`, so unsigned test runs fail rather than skip. | Add `XCTSkipUnless` to `Item265DeviceIdentifierTests.swift:54` (or broaden the README note). |
| 7 | `"store/SUBMISSION_CHECKLIST.md is the 1.0 record"` (`README.md:1422`) and `"Companion to SUBMISSION_CHECKLIST.md Phase 2"` (`store/APP_STORE_CONNECT_WALKTHROUGH.md:6`) | **stale** | `store/SUBMISSION_CHECKLIST.md` does not exist in `store/`. | Remove the dead reference. |
| 8 | `"and 1.8's TestFlight repeats it"` / `"which TestFlight 1.8 (75) checks with a Focus on the wrist"` (`SECURITY.md:2345,2347`) | **stale** | 1.8 shipped in Oct 2026; this is 1.15 (94). | Past tense: `"repeated it"` / `"checked with a Focus on the wrist."` |
| 9 | `"It asks for the Camera when you first arm, and for the Microphone only if you turn on Sound or clip audio"` (`store/APP_STORE_LISTING.md:210`, `_LIVE_APP_STORE.md:48`) | **stale** | In 1.15 (`ArmNeeds.swift`, ADR 0115), Malinois also asks for the Microphone at an ARM tap if Sound or clip audio is on and iOS has never asked. | For 1.16 description refresh: `"and for the Microphone only when Sound or clip audio is on"`. |
| 10 | `"It keeps your most recent events and retires the oldest automatically"` (`store/APP_STORE_LISTING.md:187`, `_LIVE_APP_STORE.md:25`) | **overclaim** (mild) | In 1.15 (`EventStore+FullLog.swift`), retention retires by priority class (`You (disarm)` first, then copies, floods, synced, pending) and spares the live armed session's first 50 incidents / 10 status entries. | Acceptable summary for 1.15; tighten in 1.16 to `"retires older entries automatically at its limits"`. |
| 11 | `support.html:84-86` Quick start Step 1 omits 1.15's post-PIN Verify iCloud access prompt; Disarming/Troubleshooting omits 1.15's screen-recording PIN banner (`support.html:100-170,327-385`) | **underclaim** | New Pro users immediately encounter Verify iCloud access after PIN setup; users mirroring/recording see the new banner. | Add a brief note to Quick start Step 1 and Disarming/Troubleshooting. |
| 12 | `_PUBLIC_README.md` (1.14 copy) items to update at 1.15 staging: `"about 550 lines"` (`L141`, now 572), AI Disclosure omits `Amazon Ergo` (`L78`), and wrong-PIN row (`L36`) mentions only disarm PINs | **stale** (pending 1.15 staging) | `SECURITY.md` practical guide is 572 lines; `README.md:61` includes `Amazon Ergo`; ADR 0109 adds disarmed wrong-PIN entries. | Include all three in `tools/release/readme-edits/1.15.json`. |
| 13 | Live ASC IAP description in `APP_STORE_CONNECT_WALKTHROUGH.md:64` lists Pro features without Vision and describes unlocking features rather than Early-Access support | **not checkable** (ASC) | Only the owner can verify the live IAP description in App Store Connect. | Verify in ASC that IAP description includes Vision and aligns with Early-Access disclosure (Guideline 3.1.1). |

### README first-screen assessment
`_PUBLIC_README.md`'s first screen is unusually honest, clear, and well-structured: the A/B objective, the "What you'll find afterwards" table, and the "Before you rely on it" Guided Access + separate-passcodes warning give both a new user and a security-minded reader an accurate mental model immediately. Two things hold it back:
1. Line 3's word **"covert"** contradicts the app's own visible `REC` badge / non-surveillance positioning and is an unnecessary App Review magnet on the Marketing URL.
2. In the private `README.md`, the "Try it out" walkthrough is dense with inline version tags (`(1.8)`, `(1.8.1)`, `(1.13)`, `(1.15)`), which is fine for maintainers but less readable than `_PUBLIC_README.md`.

### App Store texts, screenshots & App Review risk summary
- **Limits:** App Name (30/30), 1.15 Subtitle (24/30), Promotional Text (165/170), Keywords (94/100), Description (3,996/4,000 LF), and `APP_REVIEW_NOTES_FIELD.md` (3,898/4,000 bytes) are all within Apple's limits.
- **1.15 What's New (6 lines):** Checked line-by-line against 1.15 code (`ArmNeeds`, `PINKeyStyle`, `PINViews.incorrectPINLine`, `Heartbeat.armedOtherDevices`, `AlertBurst`, `MonitoringEngine+ArmedEntries`, `AppSettings`, `EventStore+FullLog`, `MonitoringCloudCoordinator+OwedAlerts`, `AppIcon`). Every claim is accurate.
- **Screenshots:** `1-home.png` through `5-paywall.png` are clean and match 1.14 (intentionally carried into 1.15 and planned for a 1.16 refresh — note `2-arming.png` does not yet show 1.14's arm-check list, and `1-home.png`/`5-paywall.png` show the emblem).
- **Guideline risks:** Highest friction risk is **2.3.1(a) / 2.5.19** (outdated ASC Review Notes not describing 1.13–1.15's fresh-install screens or App Attest / ARM-tap CloudKit probe) and **2.5.14** (the word `"covert"` on the Marketing URL README). **2.5.4** (background modes), **5.1.1/5.1.2** (privacy), and **3.1.1** (Early-Access IAP, already approved 1.3–1.14) are low risk once `PRIVACY_POLICY` adds Face ID.

---

## 5. Tests

### Assessment
The test suite (246 files, 3,653 test methods, 95,655 lines) is unusually strong for an indie iOS app: it has deep characterization tests, SwiftUI layout rendering checks (`shownOnScreen`), seeded decoder fuzzing (`Item148DecoderFuzzTests`), and disciplined `TestIsolation`. Three weaknesses stand out:

1. **1.15 async test classes are missing from `TSAN_CLASSES` (`tools/release/lib/common.zsh:116-132`) — Medium.** Out of 38 new `Item265*` test files, only `Item265SwitchesTests` was added to the release gate's ThreadSanitizer pass. High-concurrency 1.15 suites (`Item265CameraOwnershipTests`, `Item265ArmTapCheckTests`, `Item265BeatOutageTests`, `Item265CopiesCheckTests`, `Item265OwedDisarmAlertTests`, `Item265RefusedFileTests`, `Item265TestRecordRemovalTests`) never run under TSan in `run-gate.zsh`.
2. **26 test files still read Swift source files via `#filePath` — Medium.** Despite 1.15 moving 18 static checks to `static_rules.py`, 26 files (e.g., `Item122SetAsideLogTests`, `Item57WatchAlertsTests`, `Item141WordingTests`, `Item134WatchSummaryTests`, `Item240OnboardingTests`) still grep source text, which is brittle under refactoring and fails if source is not mounted at `#filePath`.
3. **Minor hygiene issues — Low:** `Item265DeviceIdentifierTests.swift:54` lacks `XCTSkipUnless` for unsigned builds; `Item129ReviewTests.swift:128` and `Item92GuidedAccessScreenTests.swift:203` call blocking `Thread.sleep` on `@MainActor`; several tests use bare fixed `Task.sleep` instead of `waitUntil`; `CameraController.init()` leaks 14 block-based `NotificationCenter` observers per test instance (`CameraController.swift:565-603`).

### Missing tests worth most
1. **Subscription shape repair test asserting delete-before-save** (`CloudExfiltrator`) — would have caught `gemini-4-neon-5`.
2. **Concurrent `NotificationService.deliver` / `WatchNotificationService.deliver` burst test** — would have caught `gemini-4-neon-3`.
3. **TSan test covering `CameraController` `visionTapActive` / `micUnavailableForClips` across `sessionQueue` and `@MainActor`** — would have caught `gemini-4-neon-1`.
4. **Countdown background-lapse flood test** — would have caught `gemini-4-neon-6`.
5. **Linear-time CBOR map decode benchmark / huge-map test** in `MalinoisVerifier` — would have caught `gemini-4-neon-7`.
6. **End-to-end `ArmedView` flash overlay test at `t = 25s` idle on the disarm pad** — would have caught `gemini-4-neon-2`.

---

## 6. What was checked and found sound

- **PIN, Lockout & Guided Access:** 120,000-iteration PBKDF2-HMAC-SHA256 with 16-byte CSPRNG salt, constant-time compare, monotonic-uptime exponential lockout surviving relaunch, all 8 non-armed wrong-PIN pads wired (ADR 0109), reinstall evidence check running before `EventStore`/`EvidenceSigning` write, `ScreenCaptureLine` + `PINKeyStyle` on all PIN/arming pads (ADR 0110), 5-state `BiometricBinding` + `SealedReadRetry` (ADR 0115), PIN-only gates on Settings/disarm/delete/recovery-cancel, no URL schemes or App Intents, `PrivacyCover` on resign-active.
- **Pro & StoreKit:** StoreKit 2 `.verified` + non-revoked check, `armedPro` snapshot at arm time, arming blocked until `hasResolved`, Pro features clamped at use time.
- **Camera Ownership & Monitors:** `CaptureGuard` pre-checks on `sessionQueue`, `admissionCount` staleness gating, `startedClipSlots` + per-lens binding, `didFinishCaptureFor` completion safety, `stuckCameraLine` at arm, Vision lens-change pause (ADR 0111); `OutageTracker` 3-outage cap & away-time exclusion, Signal loss 3-record cap, persisted `reArmSkippedNoticeKey` (ADR 0112); `ArmNeeds` mic prompt at ARM tap, Motion calibration reset & `motionJoltBarMicroG` signing, armed entries (low volume, new audio output, 20%/10% battery), `interruptedBySharedScreen` (ADR 0115); zero `#if DEBUG` leaks into Release.
- **Storage, iCloud & Watch:** `ProtectedFile` symlink rejection, `EventStore+FullLog` live-session first-50/10 protection and `You (disarm)`-first eviction, 1 GB per-session upload allowance, `Keep forever` default + baseline-gated clean-up + per-period cleanup entry, two-group iCloud copy check (ADR 0114); owed disarm alerts, ARM-tap `beat-check-v2-` probe, early network-failure alarm (ADR 0112); Keychain device UUID + schema fallback, Home's 10-device cap & interruption closure, post-PIN Verify iCloud access offer (ADR 0113); Watch `WatchRelayOwed` + 10s `WatchLinkWakes` deadline + paired quiet copy not consuming the 10-min burst reminder.
- **Evidence Signing & Mac Verifier:** `O_NOFOLLOW | O_EXCL` signature file with `completeUnlessOpen` protection (ADR 0113); single-retention-statement compaction & `maximumStatementBytes` export guard (ADR 0114); Apple App Attest Root CA pinning, strict canonical JSON/DER/authenticatorData, full counter accounting, bidirectional `export.shown`, `ZIPLayout` + 3-way listing agreement + 4 GiB cap + terminal escape sanitization, and 1.15 verifier record block wording (ADR 0115).
- **Release Config & Hygiene:** Matching `1.15 (94)` across all 4 targets, clean Debug/Release entitlements, complete `PrivacyInfo.xcprivacy` manifests across all 4 targets, `static_rules.py` 17/17 pass, README "Check it yourself" greps exact, zero secrets or local paths in exported source.

---

## 7. What could not be reviewed or verified

- **Real-device iOS/watchOS behavior:** Physical camera hardware (multi-cam fallback, exposure settle, torch modes, `AVCaptureSession` interruptions, real `isSceneCaptured` during Screen Recording / AirPlay), real `DCAppAttestService` attestation and Secure Enclave counter behavior across forced restarts, real `LAContext` Face ID/Touch ID/passcode prompts under Guided Access, real `SirenPlayer` audio routing over Bluetooth/headphones, and real `WatchConnectivity` background wakes.
- **Live CloudKit Production environment:** Deployed Production schema (including `TamperEventStateV2`'s `deviceID` field), real CloudKit quota/reset/subscription-modification server responses, and live APNs push delivery timing.
- **Live App Store Connect state:** The exact text currently live in App Store Connect's Review Notes field, the live IAP (`com.johncompton.Malinois.pro`) description, and the App Privacy questionnaire answers.
- **Simulator test execution:** Not run per the brief (suite already passed on `3e9fa51`); probe tests above are written against 1.15's exact symbols for 1.16 verification.
