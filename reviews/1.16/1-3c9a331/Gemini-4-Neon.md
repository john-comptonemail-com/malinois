What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

Model: Gemini 4 Neon (`google/gemini-4-neon`) | Reasoning effort: high (`1.00`) | Date: 2026-12-20

# Adversarial Review of Malinois 1.16 (95) — Reviewer `neon`

Reviewed read-only from `/review/in` (private commit `3c9a331`, 2026-12-19), with zero tests, builds, probes, or mutations run.

---

## 1. For the owner, in plain English

### Overall assessment

**Malinois 1.16 (95) is solid, disciplined engineering — and close to ready, but it should not go straight to the App Store or public source publication without fixing three concrete defects.** The core anti-tamper security boundaries (PIN storage and rate limiting, Guided Access coaching, record-before-response durability, evidence signing and the Mac verifier's new `--root` warning, iCloud account verification, alert extensions, and hostile-value bounds) are well-defended and backed by thorough regression tests.

However, my read-only review found **one real evidence-metadata bug in the new 1.16 download/size-limit path**, **one deterministic blocker in the public-release script**, **one PIN-screen edge case that can wedge a read gate blank**, **one visual clipping flaw in the new App Store slot-5 screenshot**, **an incomplete test-suite cleanup of Keychain skips**, **one rare full-disk bug in iCloud verification**, and **five out-of-date document claims** (including an unmarked stale paragraph in ADR 0117 and stale alarm wording in the private README).

### The most serious problems (and what to do about each)

1. **Downloading a pruned photo back from iCloud, then losing iCloud's copy later, poisons the event across all devices (`neon-1`, High, uncommon).**
   If the 2 GB cap removes a photo with its iCloud check still owed (`"It isn't known whether iCloud has a copy"`), and you tap *Download full evidence from iCloud* to bring it back, Malinois keeps the check owed and never records that iCloud held that file. If iCloud's retention clean-up (or manual `"Free up iCloud space"`) later deletes that old photo from iCloud before a sweep runs the check, the sweep marks the event **permanently lost** (`mediaDiscarded = true`) and immediately re-uploads both the photo **and** that permanent loss flag to iCloud. Your iPhone then shows the full photo right above `"The storage cap removed the local full capture. No copy is available in iCloud."`, and your iPad permanently hides the download button even though the photo was just uploaded again.
   **What to do:** Record the downloaded slot in `uploadedMedia` when a download lands on a first-hand event, never mark `mediaDiscarded = true` while the event has local camera files, and hide the loss line when local camera files are present.

2. **The public source release script will fail on 1.16 because of the new device-probe test file (`neon-2`, High, everyday for publication).**
   `MalinoisTests/Item276SubscriptionProbeTests.swift` contains `func testTheShapeRepairOnRealICloud()`, which skips itself on every simulator run unless `MALINOIS_NEON5_PROBE=1` is set. So the simulator runs 4,014 tests and the Mac lane runs 85 (`4,099` total), while `tools/release/lib/readme.py` counts `4,100` test functions in `MalinoisTests/` and halts `stage-public.zsh` because `4,100 != 4,099`. The `TEST_COUNT` formula in `tools/release/README.md` is off by 1 for the same reason.
   **What to do:** Remove `Item276SubscriptionProbeTests.swift` from `MalinoisTests/` once the Development probe is finished (or exclude device-probe files from `readme.py` and `tools/release/README.md`).

3. **Opening the Event Log or Test Sensors PIN gate during an app-activation transition can leave the keypad permanently blank (`neon-3`, Medium, uncommon — invariant VERIFIED, real-device timing SUSPECTED).**
   1.16's new PIN-pad guard waits for both SwiftUI's `scenePhase != .inactive` and UIKit's `UIApplication.shared.applicationState == .active`, but only listens for `scenePhase` changes — never `UIApplication.didBecomeActiveNotification` — and runs that check before checking whether Face ID unlock is even turned on. If the gate appears (for example after tapping a tamper notification) when `scenePhase` is already `.active` while `applicationState` lags behind by a frame, the pad stays blank (title and Cancel only, no keys and no Face ID) until you tap Cancel — even with Face ID unlock off.
   **What to do:** Check `allowBiometrics && settings.biometricUnlock` before `malinoisActive`, and also listen to `UIApplication.didBecomeActiveNotification` to release a waiting offer.

4. **The new App Store slot-5 screenshot (`5-paywall.png`) slices the bottom privacy sentence in half behind the blue `"Support Malinois"` button (`neon-5`, Low, everyday).**
   `PaywallView`'s bottom bar has no top padding inside `.background(.bar)`, so on 6.9" and 6.5" iPhones the text `"Your data stays yours. No account, no server, nothing sent to"` is visibly cut in half along the top edge of the blue button in both the raw and headline screenshots.
   **What to do:** Add top padding to `purchaseBar` (or tighten spacing slightly so the Early-Access sheet fits above the bar on 6.9") and retake `5-paywall.png` while retaking the Event Log screenshot on TestFlight.

5. **The 1.16 test-suite cleanup of Keychain skips was only partially applied (`neon-4`, Medium, uncommon for development).**
   1.16 added `KeychainTestEntitlement.require()` so tests only skip on an unsigned build (`errSecMissingEntitlement`), never when the tested Keychain call itself fails. Twelve test files were updated, but **48 `XCTSkipUnless(KeychainService...)` calls across 15 files** (including 19 in `KeychainServiceTests.swift` itself) and **27 `XCTSkipUnless(verified/enrolled, ...)` file-write skips across 18 files** still turn real regressions into skips during local Xcode runs.
   **What to do:** Migrate the remaining calls (safe to schedule after 1.16 because the release gate already fails on any skip).

6. **Out-of-date claims in ADR 0117, ADR 0114, and the private README (Section 4).**
   ADR 0117 still says removing an unsynced sustained-activity file marks nothing (changed three days later by BACKLOG 281's `fable-1`), ADR 0114 still lists two limits fixed in 1.16, and the private `README.md`'s spare-phone section still uses the pre-1.16 wording for `"Alarm on suspected attack"`.
   **What to do:** Update ADR 0117, ADR 0114, and `README.md` before staging 1.16.

### What 1.16 must fix before the App Store vs. later

- **Fix before 1.16 submission / publication:**
  - **`neon-1`** (prevent `resolveDiscardCheck` from setting monotonic `mediaDiscarded = true` on events whose full capture was downloaded back).
  - **`neon-2`** (unblock `stage-public.zsh` / `readme.py` test-count mismatch from `Item276SubscriptionProbeTests.swift`).
  - **`neon-3`** (6-line guard + `didBecomeActiveNotification` listener in `PINViews.swift` so a read gate cannot wedge blank).
  - **`neon-5`** (polish `PaywallView` bottom bar and retake `5-paywall.png` alongside the planned Event Log screenshot retake).
  - **Document fixes** in `docs/adr/0117`, `docs/adr/0114`, `README.md:847-852`, and `tools/release/README.md:162-164`.
- **Safe to defer to after 1.16:**
  - **`neon-4`** (migrating the remaining 48 Keychain and 27 enrollment `XCTSkipUnless` sites — the release gate already bans skips).
  - **`neon-6`** (rare-compound Verify rejection after a transient full-disk commit failure during `userRecordName()` — can be documented as a stated limit or fixed in the rebuild).

---

## 2. The security model

### The model as the project states it

Malinois's stated goal (`README.md`, `_PUBLIC_README.md`, `SECURITY.md`) is **tamper detection, not device locking**: either you return to your unattended iPhone in the same state you left it, or you know unauthorized access was attempted or succeeded — even by someone who knows your iPhone passcode.

- **Assets protected:** (1) The local tamper log and media (integrity against single-entry deletion and crashes; confidentiality behind the Malinois PIN and iOS Data Protection); (2) the Malinois PIN (salted PBKDF2-HMAC-SHA256, 120,000 iterations, device-only Keychain, monotonic uptime lockout up to 1 hour); (3) the owner's private CloudKit database (installation-bound account verification requiring Face ID/Touch ID/passcode, per-event account binding, explicit backup switch); (4) verifiable authenticity of shared evidence ZIPs (Secure Enclave App Attest key, monotonic signature counters, offline Mac verifier); (5) owner privacy (no developer server, no analytics, no third-party SDKs, no public error descriptions in OSLog).
- **Assumptions required from the owner:** Guided Access turned on with its **Side Button** and **Volume Buttons** options off and other options at defaults; a distinct Guided Access passcode (different from iPhone passcode) with Face ID/Touch ID off for ending Guided Access; a distinct Malinois PIN; other accessibility features (Voice Control, AssistiveTouch) off; a device passcode set; USB restricted mode (ask before wired accessories); and (for Pro off-device durability) iCloud verified, backup on, network available, and Advanced Data Protection enabled if E2EE is desired.
- **Explicit non-goals / stated limits:** Cannot stop a forced restart (hardware-level), app deletion once out of Guided Access, a device wipe, or a Faraday bag / offline destruction before upload; cannot control hardware volume buttons; cannot read Voice Control or Guided Access's Side Button option; cannot prove which physical iPhone made a signed ZIP or that the phone's clock was right; does not pause CloudKit requests during iOS `"temporarily unavailable"` / error 36 (ADR 0116); an incident can still upload before a failed alert-subscription setup retries (ADR 0116, stated uncommon High limit).

**Coherence judgement:** The model is unusually honest, coherent, and well-aligned with iOS platform constraints. Where iOS cannot enforce a guarantee, Malinois turns the gap into a visible signal (`Monitoring interrupted`, `Armed for`, `Last armed`, `Guided Access ended while armed`, `Signal loss`, heartbeats, App Attest signatures) and discloses the remaining gaps plainly in `SECURITY.md`.

### Adversary-by-adversary analysis

| Adversary | What Malinois detects & records | What Malinois prevents | What it openly does not do (and doc check) |
|---|---|---|---|
| **1. Thief / snoop with armed phone, no PIN** | Movement/tilt (`MotionMonitor`), taps/swipes (`Touch`, always on), cable plug/unplug (`PowerMonitor`), approach (`ProximityMonitor`), sound (`AudioMonitor`, Pro), scene motion (`VisionMonitor`, Pro, warm camera), wrong disarm PINs (front still + record), signal blackout / failed upload (`Signal loss` + siren), forced restart / kill (`Monitoring interrupted` on next launch), Guided Access ending while live, thermal `serious`/`critical`, clock jumps ≥ 60s, new audio output, low battery/volume. | Disarming inside the app without the PIN; single-entry deletion; app-switching / Control Center / Siri / soft power-off **while Guided Access is on with Side Button off and accessibility features at defaults**; app-switcher evidence leaks (`PrivacyCover`); burying initial evidence via sensor flooding (coalescing + live session's first 50 incidents/10 status rows protected); bypassing lockout via app kill or wall-clock jump; muting Siren mode via Bluetooth/headphones (pins speaker). | Cannot stop a forced restart, Faraday bag / offline destruction, covering lenses, or hardware volume buttons if Guided Access Volume Buttons wasn't disabled; cannot hide REC/iOS dot (2.5.14); cannot detect Voice Control or AssistiveTouch. **Docs:** Accurately stated in `SECURITY.md`, `support.html`, and `_PUBLIC_README.md` (with `1.16.json` edits); private `README.md:847-852` has one stale alarm paragraph (Section 4). |
| **2. Someone who knows the owner (passcode / social knowledge)** | Wrong PINs on every PIN screen (arm, Event Log, Settings, Test Sensors, Change PIN, Delete set-aside log, stop re-arm, resume); PIN changes; protection setting changes; backup off; reinstall (`reinstalled` status entry when no earlier log survived); Face ID enrollment changes (auto-disables biometric unlock via `BiometricBinding`). | Re-setting a forgotten PIN without deleting the app (and deleting the app wipes local evidence); bypassing disarm with Face ID/Touch ID (disarm, Settings, Change PIN, Delete set-aside log never accept biometrics); keeping Face ID unlock working after adding a face with the iPhone passcode (`domainState.biometry.stateHash`); accessing iCloud evidence on a reinstall without passing device auth; farming a fresh Pro trial via reinstall. | Someone with the **iPhone passcode** can force-restart to exit Guided Access and use the phone, or delete & reinstall Malinois and pass `Forgot PIN?` + `Verify iCloud access` (which deletes local evidence and leaves a `reinstalled` entry). Someone with the **Guided Access passcode** can exit Guided Access and swipe Malinois away (`Monitoring interrupted` recorded on next launch). Someone with the **Malinois PIN** can disarm and weaken settings (all logged). **Docs:** Clearly stated in `SECURITY.md`. |
| **3. Someone with owner's iCloud / other device / backup / developer** | Local edits/deletions from restored backups leave App Attest `absence` statements (`signedRecordsGone`) or break HMAC-protected `limit-removals.json`; tampered full-media downloads from iCloud are rejected by SHA-256 comparison against what this phone signed (`EvidenceSigner` + `MonitoringCloudCoordinator+Transfers.swift:926, 944`); forged meta `eventID` fields no longer redirect iCloud retention purges (`Item280PurgeIdentityTests.swift`); malformed/hostile JSON & CloudKit values are bounded or quarantined. | Cross-account evidence exfiltration (`CloudEnrollment` per-event binding + lease rechecks); developer access to any evidence (no server, private CloudKit DB only); alert extensions reading private records (zero entitlements). | Someone with the owner's iCloud account (or Apple without Advanced Data Protection) can read/modify/delete CloudKit records (though tampered downloads of this phone's signed captures are rejected on re-download, and `checkCloudCopies` detects bulk deletions). Device backups carry local evidence and settings (not Keychain `ThisDeviceOnly` items or `Enrollment/state.json`). **Docs:** Accurately stated in `SECURITY.md` and `PRIVACY_POLICY.md`. |
| **4. App Review** | N/A (compliance adversary). | Hidden/dormant features (`hidden_feature_scan.py` + `release-checks.json` strip all `*ForTesting` and Debug seams); undisclosed recording (un-suppressible red `REC` row on every Malinois screen while camera runs, plus system indicator); unauthorized background modes (`remote-notification` only); data collection claims match empty `NSPrivacyCollectedDataTypes` across all 4 `PrivacyInfo.xcprivacy` manifests and required-reason APIs (`CA92.1`, `35F9.1`, `C617.1`, `85F4.1`). | Live App Review Notes field in ASC hasn't been updated since initial approval (`APP_REVIEW_NOTES_FIELD.md` stops at 1.8.2); `APP_REVIEW_NOTES.md` has full 1.16 notes ready if asked. `5-paywall.png` clips its bottom privacy sentence (`neon-5`). |
| **5. Owner on a bad day (offline, full disk/iCloud, low battery, watch off, crash/downgrade)** | Surfaces low storage (<1 GB), low battery (≤20% / ≤10%), full iCloud (`noteRefusal(quota: true)`), iCloud needing attention (status 4 / error 36), unreadable/failing log (`Arm anyway` double-tap), corrupted log (set aside, readable/shareable/deletable), settings reset (`settingsReset`), crash-loop re-arm skip (`reArmSkipped`), watch alerts over 1 hour old (single summary), watch alerts cut off by 10s wake cap (`WatchRelayOwed`), locked launch (`UnlockWait` + settings canary). | Silent evidence loss on crash/kill (sync'd write-ahead journal `F_FULLFSYNC` before response); overwriting sealed PIN/settings/log on locked background launch; silent downgrade of Pro while StoreKit resolves; unbounded watch wake kills (`WatchLinkWakes` 10s cap). | **Gap found (`neon-1`):** downloading a pruned capture back onto an event with `mediaDiscardUnchecked == true` then losing iCloud's copy sets permanent `mediaDiscarded = true` on a record with local full media and re-uploads that contradiction. **Gap found (`neon-3`):** `PINEntryView` can wedge blank if `scenePhase == .active` precedes `applicationState == .active`. **Gap found (`neon-6`):** transient full-disk commit failure during `userRecordName()` causes a passing Verify to fail. |
| **6. Recipient / forger of a shared evidence ZIP** | Mac verifier (`malinois-verify`) verifies App Attest cert chain against built-in Apple App Attestation Root CA, App ID SHA-256, P-256 signatures, monotonic counters, key-chain lineage, export statement coverage (`shown`), SHA-256 of every attachment/trace, absence/unkept statements, strict ZIP layout (`ZIPLayout` + three listings + unpacked check against symlinks/traversal/case-collisions/`__MACOSX`/`._*`), terminal-escape sanitization, and `--root` non-Apple root verdict (`NOT CHECKED AGAINST APPLE`, exit 3). | Forging a bundle that gets `PASS` / exit 0 without an Apple-certified Malinois key; slipping unsigned files in or beside a bundle; smuggling hidden content via ambiguous ZIP headers/extra fields; injecting terminal escapes (`PASS` spoofing). | Openly does **not** prove which physical iPhone signed, that the phone's clock was accurate, that the event wasn't staged, that the binary was App Store rather than TestFlight/Dev (though `KEYS` prints environment/channel), or that a counter rolled back by a forced restart didn't hide a second signature at that counter (verifier explicitly warns when counters repeat). **Docs:** Every limit matches `SECURITY.md` and `MalinoisVerifier.swift`. |

### Security model gaps & recommendations

- **Quick fixes (1.16):**
  1. Fix `neon-1` (`MonitoringCloudCoordinator+Transfers.swift`, `EventStore.swift`, `EventDetailView.swift`) so downloaded media never gets permanently poisoned with `mediaDiscarded = true`.
  2. Fix `neon-2` (`Item276SubscriptionProbeTests.swift` / `tools/release/lib/readme.py`) so 1.16's public source mirror stages cleanly and states the exact executed test count.
  3. Fix `neon-3` (`PINViews.swift`) so read-gate PIN pads cannot wedge blank on activation transitions.
- **Design changes (post-1.16 rebuild — already aligned with ADRs 0116 & 0117):**
  1. Single CloudKit runner with a true error-36 / `temporarilyUnavailable` pause gate and subscription-setup ordering before incident uploads (already acknowledged in ADR 0116).
  2. Unified per-file receipt & iCloud-cleanup state so the 2 GB local cap knows which files actually have a surviving iCloud copy (already acknowledged in ADR 0117).

---

## 3. Findings

Ordered per rubric: **everyday and uncommon** first (most severe first), then **rare compound and adversarial**.

| ID | Severity | Who encounters it | Status | Area | What is wrong | Concrete situation | Evidence | Smallest fix | Test / mutation | Fix in |
|---|---|---|---|---|---|---|---|---|---|---|
| **neon-1** | **High** | **uncommon** | **VERIFIED** | 2 GB cap / Download / iCloud discard check | Downloading full media back onto a first-hand event with `mediaDiscardUnchecked == true` leaves `mediaDiscardUnchecked = true` and `uploadedMedia = nil`, and `capturesAwaitingDiscardCheck` / `resolveDiscardCheck` do not check `storedCameraNames.isEmpty`. When iCloud later lacks that file, `resolveDiscardCheck` sets monotonic `mediaDiscarded = true` **and** `cloudSyncState = .pending` on an event holding local full media, causing the same sweep pass to upload the full capture together with `"mediaDiscarded": true` and `EventDetailView` to display the full photo alongside `"No copy is available in iCloud"`. | A first-hand event with `uploadedMedia == nil` (e.g., pre-1.8.2 upgrade, backup restore, or post-wipe epoch bump) is byte-pruned (`mediaDiscardUnchecked = true`). Owner taps *Download full evidence from iCloud* and brings the photo back. Before `checkDiscardedCaptures` runs, iCloud retention / `"Free up iCloud space"` / iCloud deletion removes the old cloud file. Next sweep runs `checkDiscardedCaptures`, finds no cloud file, sets `mediaDiscarded = true` + `.pending`, and 6 lines later (`PendingSweep.swift:280`) re-uploads the full photo **with** `mediaDiscarded: true`. This iPhone shows the photo + loss warning; every other device pulls sticky `mediaDiscarded = true` and permanently hides Download even though iCloud now holds the photo. | `EventStore.swift:2428-2451`, `MonitoringCloudCoordinator+Transfers.swift:923-959`, `MonitoringCloudCoordinator+CloudCopies.swift:208-220`, `MonitoringCloudCoordinator+PendingSweep.swift:274-280`, `EventDetailView.swift:252-267, 294-297`, `Event.swift:1255`, `EventStore.swift:476, 540-543, 2399`; confirmed by `Item276FileCopiesTests.swift:618, 654`. | (1) In `place()`, record the downloaded camera token on `current.uploadedMedia` for first-hand events (and clear `mediaDiscardUnchecked = nil` if all slots are local); (2) in `capturesAwaitingDiscardCheck` and `resolveDiscardCheck`, never mark `mediaDiscarded = true` when `!storedCameraNames.isEmpty`; (3) guard `EventDetailView.swift:252` on `current.storedCameraNames.isEmpty`. | See XCTest below (`testDownloadedCaptureIsNeverMarkedDiscardedByLaterSweep`). | **1.16** |
| **neon-2** | **High** | **everyday (release publication)** | **VERIFIED** | Release tools / Tests | `Item276SubscriptionProbeTests.swift:188` declares `func testTheShapeRepairOnRealICloud()` which `defaultTestSuite` omits unless `MALINOIS_NEON5_PROBE=1`. Simulator runs execute `4,014` tests and macOS-only classes hold `85` (`4,099`), while `tools/release/lib/readme.py:210-224` counts `4,100` `func test...(` declarations in `MalinoisTests/` and aborts `stage-public.zsh`. | On 1.16 release day, `stage-public.zsh --tests 4014` invokes `readme.py`, which computes `test_funcs = 4100` vs `tests + macos_only_funcs = 4014 + 85 = 4099` and halts with `"the staged tree holds 4100 test functions, but the suite ran 4014 and the macOS lane 85 more"`. Computing `TEST_COUNT` from `tools/release/README.md:162-164` gives `4,015`, breaking `run-gate.zsh` too. | `MalinoisTests/Item276SubscriptionProbeTests.swift:129-134, 188`; `tools/release/lib/readme.py:209-224`; `tools/release/lib/common.zsh:73-74, 122-123`; `tools/release/stage-public.zsh:149-167`; `tools/release/README.md:162-164`; `_REVIEW_PROMPT.md:157, 282`. | Remove `Item276SubscriptionProbeTests.swift` from `MalinoisTests/` once the one-off Development probe is complete (or add an explicit `--excluded-probes` / `DEVICE_PROBE_TEST_CLASSES` exclusion in `common.zsh`, `stage-public.zsh`, `readme.py`, and `tools/release/README.md`). | Run `readme.counts(...)` against a tree containing `Item276SubscriptionProbeTests.swift` with `tests = 4014` and `macos_only = MACOS_ONLY_TEST_CLASSES`; raises `SystemExit`. | **1.16** |
| **neon-3** | **Medium** | **uncommon** | **SUSPECTED** (dead-state invariant **VERIFIED**; real-iOS activation race **SUSPECTED**) | PIN screens (`PINEntryView`) | `PINEntryView.malinoisActive` checks `scenePhase != .inactive && UIApplication.shared.applicationState == .active`, but `PINEntryView` only observes `.onChange(of: scenePhase)` and never `UIApplication.didBecomeActiveNotification`, and `tryBiometrics()` checks `malinoisActive` **before** `allowBiometrics && settings.biometricUnlock`. | Owner (even with Face ID unlock OFF, the default) taps a tamper notification or opens the Event Log / Test Sensors gate right as the app activates. If `onAppear` (or `.onChange(of: scenePhase)` to `.active`) runs while `UIApplication.shared.applicationState` is still `.inactive`/`.background`, `tryBiometrics()` sets `offerWaiting = true` and `offerSettled = false`. `showsKeys(...)` hides the keypad (`allowBiometrics == true`). When `applicationState` finishes becoming `.active`, `scenePhase` does not change again, leaving the PIN gate permanently blank (title + Cancel only) until Cancel. | `Malinois/Views/PINViews.swift:756-758, 822-823, 875-889, 908-913, 939-949`; `MalinoisTests/Item276ScreensFixesBuildTests.swift:276-289` (never varied `applicationState`). | (1) In `tryBiometrics()` / `offerBiometrics()`, return early when `!allowBiometrics || !settings.biometricUnlock` **before** checking `malinoisActive`; (2) observe `UIApplication.didBecomeActiveNotification` in `PINEntryView` and run the same `if offerWaiting` retry block when `malinoisActive` becomes true. | See XCTest below (`testPadWithApplicationStateLaggingScenePhaseStillShowsKeys`). | **1.16** |
| **neon-4** | **Medium** | **uncommon (dev / CI)** | **VERIFIED** | Test suite | 1.16's Keychain skip hardening (`Item276KeychainEntitlementTests.swift:5-8`) left **48 `XCTSkipUnless(KeychainService...)` sites across 15 files** (including 19 in `KeychainServiceTests.swift` and 2 in `Item152TwoGuardsTests.swift` beside a migrated 3rd test) skipping on the operation under test, plus **27 `XCTSkipUnless(enrolled/verified, ...)` sites across 18 files** skipping on plain JSON file writes (`CloudEnrollment.enroll()`). | A code regression breaking `KeychainService.setPIN` or `CloudEnrollment.enroll` turns 48 Keychain tests or 27 enrollment tests into skips (`"Keychain unavailable"` / `"the enrollment could not be written"`) instead of failures in interactive Xcode runs. | `MalinoisTests/Item276KeychainEntitlementTests.swift:5-8`; `KeychainServiceTests.swift:28, 80, 101, 124, 235, 260, 285, 310, 323, 333, 367, 383, 402, 418, 442, 461, 486, 499, 510`; `Item152TwoGuardsTests.swift:385, 404` vs `:421`; `Item265PINScreensTests.swift:56, 553, 601, 884, 891`; `Item144ArmPINCheckTests.swift` (7 sites); `Item276HostileValuesFuzzTests.swift:418` vs 18 older files. | Replace the 48 Keychain `XCTSkipUnless` lines with `try KeychainTestEntitlement.require()` + `XCTAssertTrue(...)`, and replace the 27 enrollment `XCTSkipUnless` lines with `XCTAssertTrue(...)`. | Mutation: make `KeychainService.setPIN` return `false` when `pin == "4821"`; 13 tests in `KeychainServiceTests` skip instead of failing. | **Later** |
| **neon-5** | **Low** | **everyday** | **VERIFIED** | UI / App Store screenshots (`PaywallView`) | `PaywallView.purchaseBar` has `.padding(.bottom, 8).background(.bar)` with **no top padding**. On 6.9"/6.5" iPhones, the bottom caption scrolls right under the upper edge of the blue button, horizontally slicing `"Your data stays yours. No account, no server, nothing sent to"` in half across all four 1.16 `5-paywall.png` App Store screenshots. | Any prospective user viewing slot 5 on the App Store, or an iPhone Pro Max owner opening the Early-Access support screen, sees half-clipped text colliding with the top of `"Support Malinois"`. | `Malinois/Views/PaywallView.swift:32-88, 108-136`; visual inspection of `store/screenshots/6.9-inch/5-paywall.png`, `store/screenshots/headlines/6.9-inch/5-paywall.png`, and `headlines/6.5-inch/5-paywall.png`. | Add `.padding(.top, 10)` to `purchaseBar` (and optionally reduce `VStack(spacing: 22)` to `16` so the full caption sits cleanly above the bar on 6.9" without scrolling), then retake `5-paywall.png` during TestFlight screenshot capture. | Visual inspection after retake; or add a frame-overlap check in `Item276ScreensWordsRoundTests`. | **1.16** |
| **neon-6** | **Low** | **rare compound** | **VERIFIED** | iCloud enrollment (`CloudEnrollment`) | If `noteAccount(account)` fails `commit(next)` (transient full disk) during `CloudExfiltrator.enrollCloudAccess()`'s initial `userRecordName()`, `commit()` calls `invalidateAccount()` (setting `resolvedAccount = nil`), yet `userRecordName()` returns `account` and `enroll()` still prompts Face ID. When `resolve()` re-calls `authorize(account)` after Face ID passes (even after storage recovers), `resolvedAccount != account` (`nil != account`) rotates `generation`, causing `enroll()`'s `generation == attempt` check to fail unconditionally and show `"Verification did not complete..."`. | Rare compound: phone verified for account A is switched to account B while disk is momentarily full; owner taps *Verify iCloud access*, frees space or transient write error clears during Face ID, passes Face ID cleanly, and Verify still fails on `generation == attempt`. | `Malinois/Services/CloudExfiltrator.swift:148-153`, `Malinois/Services/CloudEnrollment.swift:150-154, 178, 187, 230-235, 244-249, 612-615`. | Check `!noteUnsaved` (or fail before prompting if `resolvedAccount != account`) before `enroll()` prompts Face ID, or allow `nil -> account` in `authorize` when `enroll` owns the same account — or state as a rare-compound limit. | (Rare compound Low — per rubric, stated limit is sufficient.) | **Later** |

---

### Detailed evidence and verification tests

#### `neon-1` — Detailed trace & XCTest

Exact quotes from `/review/in`:
- `"events.filter { $0.mediaDiscardUnchecked == true && !$0.isMirrored && $0.keptLocal != true }"` (`Malinois/Services/EventStore.swift:2450`)
- `"if landed.isEmpty, known.isEmpty {\n            events[idx].mediaDiscarded = true\n            if events[idx].cloudSyncState == .synced { events[idx].cloudSyncState = .pending }\n        }"` (`Malinois/Services/EventStore.swift:2433-2436`)
- `"if let lease { await checkDiscardedCaptures(lease: lease) }"` (`Malinois/Services/MonitoringCloudCoordinator+PendingSweep.swift:274`) followed immediately by `"var pending = Self.sweepOrder(eventStore.events.filter { $0.cloudSyncState != .synced && backupAllows($0) })"` (`Malinois/Services/MonitoringCloudCoordinator+PendingSweep.swift:280`)
- `"if current.mediaDiscarded == true {\n                Label(\"The storage cap removed the local full capture. No copy is available in iCloud.\""` (`Malinois/Views/EventDetailView.swift:252-253`)
- `"XCTAssertEqual(back.mediaDiscardUnchecked, true, \"the check stays owed, as in 1.15 (f2g4)\")"` (`MalinoisTests/Item276FileCopiesTests.swift:618`)

XCTest demonstrating the bug against the current code (add to `Item276FileCopiesTests`):

```swift
func testDownloadedCaptureIsNeverMarkedDiscardedByLaterSweep() async throws {
    let phone = try await Item265Rig.phone()
    phone.store.mediaBudgetForTesting = 8
    phone.store.discardNeedsCheck = { _ in true }
    let event = try photoEvent(phone.store, at: Date().addingTimeInterval(-300), bytes: 20, synced: true)
    phone.enrollment.registerLocalEvent(event)
    phone.store.add(event)
    await settle(phone.store)
    XCTAssertEqual(logged(phone.store, event)?.mediaDiscardUnchecked, true)

    // Download brings the full photo back locally.
    phone.store.mediaBudgetForTesting = 20_000
    let photo = FileManager.default.temporaryDirectory.appendingPathComponent("neon1-\(UUID().uuidString).jpg")
    try Self.picture().write(to: photo)
    defer { try? FileManager.default.removeItem(at: photo) }
    phone.engine.fullMediaFetchForTesting = { _, _ in
        .init(media: [.init(slot: "front", camera: "front", fileURL: photo)], complete: true)
    }
    let dl = await phone.engine.downloadFullEvidence(for: event.id)
    XCTAssertTrue(dl.landed && dl.complete)

    // Later, iCloud no longer has the file (e.g., retention purge), and a sweep pass checks discards.
    phone.engine.cloudPresenceForTesting = { _ in [] }
    let lease = try XCTUnwrap(await phone.cloud.acquireCloudLease())
    await phone.engine.checkDiscardedCaptures(lease: lease)

    let after = try XCTUnwrap(logged(phone.store, event))
    XCTAssertNotNil(after.mediaFilename, "the full photo is still on this iPhone")
    XCTAssertNotEqual(after.mediaDiscarded, true, "a record with local full media must not be marked discarded")
    XCTAssertEqual(after.cloudSyncState, .synced, "must not reopen to upload mediaDiscarded=true")
}
```

#### `neon-3` — Detailed trace & XCTest

Exact quotes from `/review/in`:
- `"private var malinoisActive: Bool {\n        scenePhase != .inactive && UIApplication.shared.applicationState == .active\n    }"` (`Malinois/Views/PINViews.swift:756-758`)
- `".onAppear {\n            tryBiometrics()\n            offerSettled = !offerWaiting   // waiting: neither keys nor the symbol until it is made or not (2.2.3)\n        }"` (`Malinois/Views/PINViews.swift:875-878`)
- `".onChange(of: scenePhase) { _, phase in\n            if phase == .background { endBiometricRequest(); sealedRetry.drop() }\n            if phase == .active, offerWaiting {   // the offer that waited, and no other (f5r5)\n                offerWaiting = false\n                tryBiometrics()\n                offerSettled = !offerWaiting\n            }\n        }"` (`Malinois/Views/PINViews.swift:882-889`)
- `"private func tryBiometrics() {\n        guard !visitEnded else { return }\n        guard malinoisActive else { offerWaiting = true; return }\n        endBiometricRequest()\n        offerBiometrics()\n    }"` (`Malinois/Views/PINViews.swift:908-913`)

XCTest to settle the `applicationState` lag (requires adding a `#if DEBUG` seam `PINScreenAuthentication.applicationStateForTesting: UIApplication.State?` read by `malinoisActive` in place of `UIApplication.shared.applicationState`, then running):

```swift
func testPadWithApplicationStateLaggingScenePhaseStillShowsKeys() async throws {
    let settings = AppSettings()
    settings.biometricUnlock = false   // default: Face ID unlock OFF
    PINScreenAuthentication.applicationStateForTesting = .inactive
    defer { PINScreenAuthentication.applicationStateForTesting = nil }
    let screen = try layOut(
        PINEntryView(title: HomeView.Gate.log.prompt, allowBiometrics: true,
                     onSuccess: {}, onCancel: {}, onFailure: {})
            .environmentObject(settings)
            .environment(\.scenePhase, .active))
    defer { screen.close() }
    try await Task.sleep(for: .milliseconds(200))
    // UIKit now finishes activating without scenePhase changing again:
    PINScreenAuthentication.applicationStateForTesting = .active
    NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    let keys = await settles { screen.recorder.actions["PIN key 1"] != nil }
    XCTAssertTrue(keys, "keys must appear once active (and immediately when biometricUnlock is off)")
}
```

---

## 4. The documents: the claims that are wrong

Only claims not true of 1.16 (95) are listed below. Planned pre-submission items already excluded by the prompt (Event Log & Watch screenshot retakes, public README generation via `1.16.json`, privacy policy effective date) are omitted.

| Document & location | Claim (short quote) | Verdict | Evidence | Suggested wording |
|---|---|---|---|---|
| `docs/adr/0117-a-record-past-its-allowance-reads-record-synced-the-still-stays-with-its-record-and-the-clean-ups-count.md:56-57` | `"Removing a sustained-activity file that never uploaded marks nothing (astra-1 (a), mythos-43), unless its record is past its armed session's allowance, which is marked lost at once (ADR 0114)"` | **stale** (unmarked change) | `Malinois/Services/EventStore+FullLog.swift:110-112, 138-140` and `MalinoisTests/Item281CapMarkTests.swift:28-63` — BACKLOG 281 (`fable-1`) changed `mediaEvictionOrder` so **every** unsynced file removed by the 2 GB cap (sustained-activity files included) is reported in `discardedBeforeUpload` and marked (`mediaDiscardUnchecked` or `mediaDiscarded`). | Add an amendment / status pointer to ADR 0117: `"Since BACKLOG 281 (fable-1, 2026-12-17), every unsynced file removed by the size limit, sustained-activity files included, is marked on its event; the eviction order itself is unchanged."` |
| `docs/adr/0114-the-clean-up-on-a-recorded-period-the-live-sessions-first-rows-an-allowance-per-armed-session-and-one-retention-statement.md:93-94, 97-98` | `"deletions iCloud confirmed in a batch that then timed out are not counted;"` and `"an older check ending after an encrypted-data reset replaces its notice with one saying 0 records upload again;"` | **stale** (unmarked change) | Fixed in 1.16: `Malinois/Services/CloudExfiltrator+RetentionAnswers.swift` + `Item276FileCopiesTests.swift:393-427` (`f2e1`) now count confirmed deletions in a timed-out batch; `MonitoringCloudCoordinator+CloudCopies.swift:127-130` + `Item273NoticeTests.swift:64-88` suppress the notice when `requeued == 0`. ADR 0114's Status block (`:5-9`) updated the evicted Vision-still limit (`:94`) but left these two unmarked. | Note both 1.16 fixes in ADR 0114's Status block beside the Vision-still note. |
| `README.md:847-852` (private README, "Spare phone as a room alarm") | `"after about 30 seconds with no network at all, a phone that has had one at any time while armed, and has not moved, sounds the siren"` and `"If a trip's evidence cannot upload because the Wi-Fi stays connected while its internet is gone, the siren sounds until you enter the PIN, even after the internet comes back."` | **stale / contradiction** (contradicts `SECURITY.md:1563-1564, 1613-1615` and `tools/release/readme-edits/1.16.json:38`) | `MonitoringEngine+Jamming.swift:25, 80-95` checks only whether the **Motion tripwire** tripped in the last 10 seconds (if Motion is off, movement is not checked), and losing + regaining connectivity stands down a failed-send siren too. The 1.16 documents sweep updated the public README edit (`1.16.json:38`), leaving private `README.md:847-852` stale. | `"unless the Motion tripwire fired in the last 10 seconds (with Motion off, that is not checked)"` and `"...even after the internet comes back, or until the phone loses the network and gets it back."` |
| `tools/release/README.md:162-164` | `"`TEST_COUNT` is the simulator suite's: the lines holding `func test` in `MalinoisTests` at the commit, less those of the classes that run on macOS only"` | **stale / contradiction** (contradicts `Item276SubscriptionProbeTests.swift:132-134, 188`) | `Item276SubscriptionProbeTests.swift:188` holds 1 `func test` skipped by `defaultTestSuite` unless `MALINOIS_NEON5_PROBE=1`, giving `4,100 - 85 = 4,015` instead of the `4,014` tests that actually execute (`_REVIEW_PROMPT.md:282`). | Retire `Item276SubscriptionProbeTests.swift` from `MalinoisTests/`, or state that device-only probes gated off by `defaultTestSuite` are subtracted too. |
| `store/screenshots/README.md:51-53` | `"`iap-paywall.png` — the review screenshot for the `com.johncompton.Malinois.pro` IAP. It shows the product name, the $9.99 one-time price, and the first benefits."` | **stale / contradiction** (contradicts `store/screenshots/iap-paywall.png`) | Visual inspection of `store/screenshots/iap-paywall.png` shows the 1024×1024 crop cuts off above the purchase button — no `$9.99` price appears, and it shows pre-Early-Access 1.1 copy (`"One time. No subscription."`, `"Evidence survives a power-off"`). | `"It shows the product name and the first two benefits (cropped above the price button; regenerate from 5-paywall.png before the next IAP submission)."` |
| `store/APP_REVIEW_NOTES_FIELD.md:59-65` | Stops at `"ALSO NEW IN 1.8 TO 1.8.2"` | **stale** (documented owner practice, noted as App Review risk) | `APP_REVIEW_NOTES.md:61-109` accurately documents 1.10–1.16 (App Attest evidence signing, set-aside logs, welcome screen, Vision slow-trip still, test alert, device ID, ARM-tap empty check record, ARM-tap mic prompt, REC on every screen), while `APP_REVIEW_NOTES_FIELD.md` has not been re-cut since 1.8.2. | Keep `APP_REVIEW_NOTES_FIELD.md` marked clearly, and if App Review asks or rejects, re-cut from `APP_REVIEW_NOTES.md` before pasting (especially naming App Attest, Vision slow-trip still, and the ARM-tap empty record). |

### README first screen & App Store compliance review

- **Public README first screen (`_PUBLIC_README.md` + `tools/release/readme-edits/1.16.json`):** Excellent. The first screen states the A/B objective, the passcode adversary, the detector-not-a-lock framing, the required Guided Access / Side Button / separate-passcode / accessibility-default setup, the `"What you'll find afterwards"` table (accurately corrected by `1.16.json`), and the `"Check it yourself"` commands (verified: `Brand.swift` is indeed the only Swift file matching `URLComponents`/`URLSession`/`URL(string`/`https?://`). Nothing critical is missing for a new or security-minded reader.
- **App Store texts, screenshots, and guidelines:**
  - **Character limits:** 1.16 Description (`store/APP_STORE_LISTING.md:217-260`), What's New (`:337-340`, 285 chars), Subtitle (`Serious Tamper Detection`, 24 chars), Promotional Text (148 chars), and Keywords (98 chars) all fit Apple's limits and accurately reflect 1.16's code (remember to paste the approved 1.16 Description and What's New over the live 1.15 text at submission).
  - **Guideline 2.5.14 (Recording indication):** Strong compliance — 1.16's `RecordingRowAboveBar` / `RecordingBadgeRow` ensures the red `REC` row shows on every Malinois screen while a camera session runs, without blocking navigation bars or cutting off bottom safe areas.
  - **Guideline 2.5.19 (Hidden / dormant features):** Clean — `hidden_feature_scan.py` and `release-checks.json` strip all Debug / `*ForTesting` seams; Early-Access is compile-time fixed (`ProEntitlements.earlyAccessProgramOpen = true`), honestly described as optional support that adds nothing.
  - **Guideline 2.3 (Accurate screenshots & metadata):** Fix `neon-5` so `5-paywall.png` does not show sliced text behind the `"Support Malinois"` button.
  - **Guideline 5.1.1 / 5.1.2 (Privacy):** `Info.plist` permission strings, all four `PrivacyInfo.xcprivacy` manifests (`NSPrivacyTracking = false`, `NSPrivacyCollectedDataTypes = []`, required-reason APIs `CA92.1`, `35F9.1`, `C617.1`, `85F4.1`), `PRIVACY_POLICY.md`, and `privacy-policy.html` are consistent and accurate.

---

## 5. Tests

### Assessment

The test suite (`MalinoisTests/`, 4,014 simulator tests + 85 macOS-only verifier tests) and release-tool tests (`tools/release/test/`) are **remarkably strong**:
- The 1.16 additions (`Item276CutBackTests`, `Item277IdentityAnswerTests`, `Item276FileCopiesTests`, `Item276AlarmConditionsTests`, `Item276CountdownLapseCapTests`, `Item276ReadingsTests`, `Item276ScreensFixesTests`, `Item276ScreensFixesBuildTests`, `Item276RECRowEdgesTests`, `Item276AlertBurstLockTests`, `Item276HostileValuesFuzzTests`, `Item276StoredValueBoundsTests`, `Item280PurgeIdentityTests`, `Item281CapMarkTests`, `Item271PullToRefreshTests`, `Item273NoticeTests`, `Item274AccountPauseTests`) drive **real coordinator/engine/store/SwiftUI paths** rather than trivial mocks, and `static_rules.py` cleanly separates structural/file checks from runtime unit tests.
- `TSAN_CLASSES` in `tools/release/lib/common.zsh:125-147` now covers all major 1.15/1.16 concurrency tests (`Item276AlertBurstLockTests`, `Item277IdentityAnswerTests`, `Item276CutBackTests`, `Item271PullToRefreshTests`, `Item276FileCopiesTests`, `Item276ScreensWordsRoundTests`, `Item276ProbeRulesTests`) and is enforced by `testlog.py --classes`.
- **Two concrete test-suite weaknesses found:**
  1. **`neon-2`:** `Item276SubscriptionProbeTests.swift` sits inside `MalinoisTests/` with a `func test...()` gated off by `defaultTestSuite`, causing `readme.py`'s source count (`4,100`) to disagree with the actual executed count (`4,014 + 85 = 4,099`).
  2. **`neon-4`:** 48 Keychain `XCTSkipUnless` calls across 15 files and 27 enrollment `XCTSkipUnless` calls across 18 files still skip on the operation under test rather than using `KeychainTestEntitlement.require()` + `XCTAssertTrue`.

### Missing tests worth adding most

1. **Download + subsequent discard check (`neon-1`):** Download full media back onto an event with `mediaDiscardUnchecked == true`, then run `checkDiscardedCaptures` when iCloud answers empty, and verify `mediaDiscarded` stays `nil` and the event is not reopened to upload `mediaDiscarded: true` alongside its local media.
2. **`PINEntryView` activation lag (`neon-3`):** Lay out `PINEntryView(allowBiometrics: true)` with `scenePhase == .active` and injected `applicationState == .inactive` (both with `biometricUnlock == false` and `true`), post `didBecomeActiveNotification` with `applicationState == .active`, and verify keys appear (immediately when `biometricUnlock == false`, or after biometric evaluation when `true`).
3. **`readme.py` check against the live repository's `MalinoisTests/` (`neon-2`):** A test in `tools/release/test/test_readme_counts.py` confirming that no file in `MalinoisTests/` overrides `defaultTestSuite` while declaring `func test...(` unless accounted for by `readme.py`.

---

## 6. What I checked and found sound

- **1.16 Area 1 (iCloud account identity & enrollment):** `CloudExfiltrator+AccountState.swift`, `CloudEnrollment.swift` (save-once hold/lift, sealed-file pending name replay, damaged-file fail-closed gate, backup exclusion on enrollment folder), `CloudExfiltrator.swift` (`resolveIdentity`, `userRecordName`, error 36 handling) — sound apart from rare-compound `neon-6`.
- **1.16 Area 2 (2 GB cap, upload allowance, Vision still, clean-up counts):** `EventStore+FullLog.swift` (mirrored flood eviction order, over-allowance records with local media treated as pending, Vision still counted and never evicted by byte cap, unsynced flood files marked), `MonitoringEngine+UploadAllowance.swift`, `CloudExfiltrator+RetentionAnswers.swift` (per-record confirmed deletion counts even on batch timeout/cancel) — sound apart from `neon-1`.
- **1.16 Area 3 (Retention record identity):** `CloudExfiltrator.eventID(fromMetaRecordName:)` and `purgeWalkEvents` (`meta-v2-` and legacy `meta-`, rejecting mismatched `eventID` fields) — sound.
- **1.16 Area 4 (Mac verifier & evidence signing):** All of `MalinoisEvidence/` and `MalinoisVerifier/` (`isApplesRoot` byte-for-byte check against built-in Apple App Attestation Root CA, `NOT CHECKED AGAINST APPLE` + exit status 3, strict `ZIPLayout` + three listings + unpacked check, terminal escape sanitization), plus `EvidenceSigner.swift`, `EvidenceKeyService.swift`, `EvidenceSignatureFile.swift`, `EvidenceExporter.swift`, `EvidenceBundleItem.swift` — sound.
- **1.16 Area 5 (Home iCloud row, pulls, Watch status):** `CloudExfiltrator+AccountState.swift`, `MonitoringCloudCoordinator.swift` (pull depth/stop/orange-line rules, status-before-evidence query order), `HomeView.swift` pull-to-refresh, `MalinoisWatch/` (`WatchAppDelegate.swift`, `WatchAlertStatus.swift`, `WatchRelayInbox.swift`, `WatchLinkWakes.swift`, `WatchAlertPairing.swift`) — sound.
- **1.16 Area 6 (Alarms, countdown lapse cap, alert burst lock):** `MonitoringEngine+Screen.swift` (5-lapse cap across countdowns & relaunch, clearing flag at go-live), `MonitoringEngine+Jamming.swift`, `AlertBurst.swift` (`recordLock` serializing clock read, decision, and commit across both extensions), `NotificationService.swift`, `WatchNotificationService.swift` (zero entitlements), `SettingsView.swift`, `ArmCheck.swift` — sound.
- **1.16 Area 7 (Sensor readings & camera captures):** All `Monitors/*.swift` (per-arm/per-dry-run clearing, empty-calibration fresh defaults for Vision/Sound/Motion, Sound `-160` filtering), `CameraController.swift` (`flagLock`, `CaptureGuard`, multi-cam rebuild settle, pending clip budget/sweep), `EvidenceCapturePipeline.swift` (fallback notice, disarm-pad flash suppression), `SirenPlayer.swift` (ramped retry anchor, speaker override, unsounded-siren log entry), OSLog privacy audit (zero public error descriptions across all `Malinois/` and `MalinoisWatch/` files) — sound.
- **1.16 Area 8 & 9 (REC row, Guided Access through calibration, screens & texts):** `ArmedView.swift` (`RecordingRowAboveBar` + `TopEdgeCut`), every sheet/cover checked for REC badge presence, `ArmingView.swift`, `RootView.swift`, `FirstArmBriefingView.swift`, `SetAsideLogView.swift`, `OtherDevicesSection.swift`, `DryRunView.swift`, `OnboardingViews.swift` — sound apart from `neon-3` and `neon-5`.
- **1.16 Area 10 (Hostile values & JSON safety):** `StoredJSON.swift`, `BoundedImageDecoder.swift`, `Item276HostileValuesFuzzTests.swift`, `Item276StoredValueBoundsTests.swift` — sound.
- **Core security:** `KeychainService.swift` (PBKDF2 120k, constant-time compare, monotonic uptime lockout with in-process mirror, sealed-vs-missing separation, `ThisDeviceOnly` keys), `DisarmEntryCoordinator.swift` (20s/30s monotonic deadlines, attribution vs presentation split), `ProEntitlements.swift` (StoreKit 2 verified transactions, sealed trial-start protection, store-intent/clamp-at-use), `ProtectedFile.swift` (no symlink following), `PrivacyCover`, `BootStamp.swift`, `ClockWatch.swift` — sound.
- **Entitlements, Info.plists, privacy manifests, `static_rules.py`, `release-checks.json`, `export.zsh`, `archive-gate.zsh`, `verify-archive.zsh`, `PRIVACY_POLICY.md`/`privacy-policy.html`, `support.html`, `APP_REVIEW_NOTES.md`, `SECURITY.md`, ADRs `0070`/`0081`/`0084`/`0101`/`0116`/`0118`/`0119`:** All checked and sound apart from the items listed in Sections 3 and 4.

---

## 7. What I could not review or verify

Because this review is strictly read-only in a Linux VM with no Xcode, macOS, simulator, or network actions:

- **Runtime execution & compilation:** I did not compile the Swift/Xcode targets, run the 4,014 simulator tests, run the 85 macOS verifier tests, run ThreadSanitizer, run `static_rules.py`, or run `tools/release/test/run-all.zsh`.
- **Real-device iOS / iPadOS / watchOS behavior:** Exact timing of SwiftUI `scenePhase` vs. `UIApplication.shared.applicationState` on notification-tap wake (`neon-3`), real AVFoundation camera/multi-cam/mic handoffs, real Guided Access / Siri / Voice Control / AssistiveTouch / Action Button / Camera Control interactions, and real App Attest Secure Enclave certification could not be executed.
- **Live CloudKit Production & Apple Watch delivery:** Real CloudKit schema compatibility, error 36 responses from Apple's servers, real APNs push delivery under Focus/Sleep, and live WatchConnectivity wake behavior were not tested.
- **App Store Connect & live GitHub Pages:** I verified the files in `/review/in` (`store/`, `_LIVE_APP_STORE.md`), not the live App Store Connect web form (such as the actual text currently stored in the live App Review Notes field, live Watch screenshots, or IAP review screenshot slot) or the live `gh-pages` deployment.
