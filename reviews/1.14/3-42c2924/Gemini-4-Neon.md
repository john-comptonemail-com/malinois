What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# Independent Review of Malinois 1.14 (92) — Gemini 4 Neon

- **Reviewer / model:** Gemini 4 Neon (`gemini-4-neon`)
- **Date:** 2026-11-23
- **Target:** Malinois 1.14 (92) at commit `42c2924` (the review folder)
- **Tests and commands run (in a separate scratch copy; review folder untouched):**
  1. `python3 -I tools/release/test/test_adr_index.py`
     - Summary: `Ran 8 tests in 0.039s` / `OK`
  2. Release-tooling probe against `tools/release/lib/adr_index.py`, `tools/release/stage-public.zsh:110`, and `tools/release/lib/verify_release.py` on a scratch copy of `docs/adr/`:
     - Summary: `Total non-template ADRs in 1.14: 98` / `Indexed by adr_index.py: 90` / `Missed by adr_index.py and stage-public.zsh: 8` (`0100` through `0107`) / `Matched by stage-public.zsh:110 sed regex: 90 of 98` / `MalinoisEvidence in APP_INPUTS: False`
  3. `swiftc -O MalinoisEvidence/*.swift MalinoisVerifier/*.swift -o <scratch>/malinois-verify && <scratch>/malinois-verify --help`
     - Summary: compiled cleanly with exit code `0` and printed usage text.
  4. **iOS Simulator note:** `xcrun simctl` could not connect to `CoreSimulatorService` from inside this execution sandbox (`Error Domain=NSPOSIXErrorDomain Code=61 "Connection refused"`), so no simulator was created or booted and no XCTest targets were executed. Every finding below marked `VERIFIED` is proven either by executed release-tool probes above or by deterministic, unambiguous code/manifest inspection; the exact XCTest probe code that would also exercise the Swift findings on a simulator is included with each finding.

---

## 1. For the owner, in plain English

### Overall judgement

Malinois 1.14 (92) is **architecturally strong and thoughtfully defended**. The core security boundaries — the PIN and its monotonic lockout, Guided Access enforcement, the write-ahead event log and its unlock-wait handling, iCloud account binding, the backup-off guarantee, evidence signing and its armed-session scoping, and the Mac verifier — all held up under adversarial code review. I found **no PIN bypass, no Guided Access bypass, no evidence-forging path, and no way for private evidence to leak to another account or a third party**.

That said, I found **five concrete problems worth your attention**, including one release-script bug that will **halt public GitHub staging on 1.14 release day**, one inaccurate Apple privacy-manifest code introduced in 1.14, one silent everyday usability trap for owners with two iPhones of the same model, one blind spot in your archive-verification script, and stale 1.13 legal/support pages.

### Problems that matter (most serious first)

1. **Your public release script will crash when publishing 1.14 to GitHub, because 1.14 crossed ADR 0100.**
   - *Concrete situation:* 1.14 adds eight new decision records (`0100` through `0107`). Both the public staging script (`stage-public.zsh`) and the ADR index generator (`adr_index.py`) still look only for files starting with `00` (`0000`–`0099`). When you run `stage-public.zsh` for 1.14, it will copy `0100`–`0107` into the staged folder, leave them out of the expected list and `docs/adr/README.md`, skip the "is this ADR still Proposed?" safety check on them, and then **abort the release** with `"STOP: the records are not the tip's set"`.
   - *What to do:* Change the pattern from `00[0-9][0-9]-` to `[0-9][0-9][0-9][0-9]-` in both files and add a `0100` test case to `test_adr_index.py` before staging 1.14.

2. **The new low-storage check declares the wrong Apple privacy-manifest reason code (`85F4.1` instead of `E174.1`).**
   - *Concrete situation:* 1.14 checks whether the iPhone has less than 1 GB free so it can warn that photos and clips may stop saving. Apple requires every app using disk-space APIs to declare *why* in `PrivacyInfo.xcprivacy`. Malinois declares `85F4.1`, which Apple defines specifically as *"display disk space information to the person using the device"* (for example, showing free bytes or minutes of video). Malinois never displays a disk-space number; it checks whether there is enough room to write files and shows a low-storage warning, which is Apple's textbook definition of **`E174.1`**. Automated App Store Connect checks accept `85F4.1` syntactically, so this slipped past upload checks, but a careful App Review check or public privacy audit will flag the mismatch.
   - *What to do:* Change `85F4.1` to `E174.1` in `Malinois/Support/PrivacyInfo.xcprivacy` before building the final 1.14 archive.

3. **If you own two iPhones of the same model and leave "Device label" blank, 1.14's new "Armed on your other devices" Home section hides them from each other — and nothing in the app or docs warns you.**
   - *Concrete situation:* Suppose an owner has two iPhone 17 Pros (personal and work/spare) on the same iCloud account and never fills in `Settings → iCloud → Device label` (blank is the default). Both phones identify themselves as `"iPhone 17 Pro"`. They arm Phone A in a hotel room and open Malinois on Phone B at dinner expecting to see Phone A listed on Home. Because Phone B filters out every record matching its own name (`"iPhone 17 Pro"`), **Phone A never appears on Phone B's Home screen at all**, making it look like Phone A failed to arm or failed to reach iCloud. Even worse, if they check from an iPad while both unlabeled iPhone 17 Pros are armed, the iPad collapses both into a single `"iPhone 17 Pro"` row — and disarming *one* phone makes the row disappear completely even while the other phone is still armed. This limit is recorded in internal ADR 0107, but Settings still just says *"Leave blank to use the model name shown"* and neither the README, SECURITY.md, nor the Support page tells users about it.
   - *What to do:* In 1.14, add one plain sentence to the Device label caption in Settings (and to README, SECURITY.md, and Support) telling owners with two devices of the same model to give each its own label. In 1.15, consider adding a per-install device ID field so devices never collide or hide each other even without labels.

4. **Your archive-verification script (`verify_release.py`) forgets to check `MalinoisEvidence/` against the tested commit.**
   - *Concrete situation:* Since 1.10, `MalinoisEvidence/` holds the shared evidence-signing format and verifier rules compiled directly into the iPhone app. Your shell scripts (`common.zsh`, `release_checks.py`) were updated to include `MalinoisEvidence`, but `verify_release.py`'s `APP_INPUTS` list was missed. If anything in `MalinoisEvidence/` ever changed between the tested commit and the archived commit, `verify_release.py` would still print `ALL CHECKS PASSED` and omit all `MalinoisEvidence/` files from the release's SHA-256 verification manifest.
   - *What to do:* Add `MalinoisEvidence` to `APP_INPUTS` in `verify_release.py` (guarding pre-1.10 replay tests where that folder did not exist yet) before archiving 1.14.

5. **The Privacy Policy, Support page, and `README.md` / `SECURITY.md` version headers are still at 1.13.**
   - *Concrete situation:* When 1.14 ships, tapping *Privacy policy* or *Help & FAQ* in Settings (or on the App Store) opens pages dated 15 November 2026 that say nothing about 1.14's test alerts (`TamperEventTestV2` written to iCloud and removed on later tests, test alerts sent over WatchConnectivity, and test IDs/record names kept locally), the new Home armed-devices list, or the arm-check list. Likewise, line 5 of both `README.md` and `SECURITY.md` still says **1.13 (91)** — and `SECURITY.md` is published verbatim to GitHub with no version check.
   - *What to do:* Update `store/PRIVACY_POLICY.md`, `store/privacy-policy.html`, `store/support.html`, and line 5 of `README.md` and `SECURITY.md` (plus the `"1.14 (in development)"` heading in `store/APP_REVIEW_NOTES.md`) before submitting 1.14 and publishing `gh-pages`.

### Verdict: TestFlight and App Store for 1.14 (92)

- **TestFlight:** Good to go once you make the 1-line `PrivacyInfo.xcprivacy` fix (`85F4.1` → `E174.1`) and add `MalinoisEvidence` to `verify_release.py` (both are tiny, zero-risk changes; you can archive right after).
- **App Store & public GitHub release:** **Do not submit or stage as-is — fix these in 1.14 first:**
  1. `gemini-4-neon-1`: Fix `00[0-9][0-9]-` → `[0-9][0-9][0-9][0-9]-` in `tools/release/stage-public.zsh` and `tools/release/lib/adr_index.py` (blocks public release staging).
  2. `gemini-4-neon-2`: Change `85F4.1` → `E174.1` in `Malinois/Support/PrivacyInfo.xcprivacy` (before the final App Store archive).
  3. `gemini-4-neon-4`: Add `MalinoisEvidence` to `APP_INPUTS` in `tools/release/lib/verify_release.py` (before running `archive-gate.zsh`).
  4. `gemini-4-neon-5` + Section 3 doc fixes: Update `PRIVACY_POLICY.md`, `privacy-policy.html`, `support.html`, `README.md:5`, `SECURITY.md:5`, and `APP_REVIEW_NOTES.md:80,145-146` (and mention the same-model device-label note from `gemini-4-neon-3` in docs and ideally `SettingsView.swift:539`).
- **Can wait for 1.15:**
  - Per-device identifier in CloudKit records so two same-model devices never collide without manual labels (`gemini-4-neon-3` architectural follow-up).
  - Tightening `MonitoringEngine+TestAlert.swift:63` from `state != .armed` to `testAlertPhaseAllowsIt` (`gemini-4-neon-6`).
  - Minor cleanups to `Malinois.storekit` and the standby `APP_REVIEW_NOTES_FIELD.md`.

---

## 2. Findings

### Everyday and uncommon findings

---

#### `gemini-4-neon-1` — Public release staging (`stage-public.zsh` and `adr_index.py`) only matches ADRs `0001`–`0099` and breaks on 1.14's ADRs `0100`–`0107`

- **Severity:** High
- **Who encounters it:** uncommon (release staging on 1.14 publication day, and every reader of `docs/adr/README.md`)
- **Status:** **VERIFIED**
- **What is wrong:** Both `tools/release/stage-public.zsh:110` and `tools/release/lib/adr_index.py:61` hard-code the pattern `00[0-9][0-9]-` for ADR filenames. Malinois 1.14 adds eight ADRs numbered `0100` through `0107`. As a result:
  1. `stage-public.zsh` unpacks `0100`–`0107` via `git archive` (line 105), but line 110 skips them — never checking whether any `0100+` ADR is still `Proposed` and never writing them into `adr-expected.txt`.
  2. `adr_index.py:61` skips `0100`–`0107`, so `docs/adr/README.md` omits all eight 1.14 ADRs and skips its `Proposed` / `Summary` validations on them.
  3. `stage-public.zsh:126-127` runs `ls docs/adr` into `adr-staged.txt` (which *does* contain `0100`–`0107`) and compares it with `adr-expected.txt` (which does not), causing `stage-public.zsh` to fail hard with `STOP: the records are not the tip's set`.
- **Concrete situation:** After App Store approval of 1.14 (92), the owner runs `zsh tools/release/stage-public.zsh --version 1.14 --build 92 ...`. Staging aborts at line 127 because 98 files are in `docs/adr` while `adr-expected.txt` lists only 90.
- **Evidence:**
  - `tools/release/stage-public.zsh:110`:
    `for f in ${(f)"$(git -C $R ls-tree --name-only $TIP docs/adr/ | sed -n -E 's|^docs/adr/(00[0-9][0-9]-.*\.md)$|\1|p')"}; do`
  - `tools/release/lib/adr_index.py:61`:
    `files = sorted(p for p in pathlib.Path(folder).glob("00[0-9][0-9]-*.md") if not p.name.startswith("0000-"))`
  - Executed probe on a scratch copy of `docs/adr/` (template removed):
    `Total non-template ADRs in 1.14: 98`
    `Indexed by adr_index.py: 90`
    `Missed by adr_index.py and stage-public.zsh: 8` (`0100` through `0107`)
    `Matched by stage-public.zsh:110 sed regex: 90 of 98`
- **Smallest fix:**
  - In `tools/release/stage-public.zsh:110`, change `00[0-9][0-9]-` to `[0-9][0-9][0-9][0-9]-`.
  - In `tools/release/lib/adr_index.py:61`, change `"00[0-9][0-9]-*.md"` to `"[0-9][0-9][0-9][0-9]-*.md"`.
  - Add a `0100-*.md` test case to `tools/release/test/test_adr_index.py`.
- **Probe that shows it:**
  ```sh
  python3 -I -c '
  import pathlib, sys
  sys.path.insert(0, "tools/release/lib")
  import adr_index
  text, count = adr_index.index_text(pathlib.Path("docs/adr"), "42c2924", "1.14")
  actual = len([p for p in pathlib.Path("docs/adr").glob("[0-9][0-9][0-9][0-9]-*.md") if not p.name.startswith("0000-")])
  assert count == actual, f"indexed {count} of {actual}"
  '
  ```
  (Fails with `AssertionError: indexed 90 of 98`.)
- **When to fix:** **1.14** (before running `stage-public.zsh`; does not touch the app binary).

---

#### `gemini-4-neon-2` — `PrivacyInfo.xcprivacy` declares the wrong Required-Reason API code (`85F4.1` instead of `E174.1`) for 1.14's free-storage check

- **Severity:** Medium
- **Who encounters it:** everyday (shipped in every 1.14 iPhone binary; evaluated by App Review and public privacy auditors)
- **Status:** **VERIFIED**
- **What is wrong:** `Malinois/Support/PrivacyInfo.xcprivacy:64-76` declares `NSPrivacyAccessedAPICategoryDiskSpace` with reason `85F4.1`. Under Apple's Required-Reason API specification, `85F4.1` is strictly for **displaying disk space information directly to the user** (in units of information such as bytes, or units of time with media type such as minutes of HD video). Malinois never displays any disk-space figure; `MonitoringEngine.refreshFreeStorage()` (`MonitoringEngine.swift:1683-1689`) reads `volumeAvailableCapacityForImportantUsageKey` solely to compare it against `ArmCheck.lowStorageThreshold` (`1_000_000_000` bytes; `ArmCheck.swift:130,251`) and display an observable warning that events, photos, and clips cannot be saved if storage fills up (`ArmCheck.lowStorageLine`, `ArmCheck.swift:96-97`). Apple's exact approved reason for checking whether sufficient disk space exists to write files (with observable user-facing behavior) is **`E174.1`**.
- **Concrete situation:** An App Store reviewer or open-source privacy auditor inspects `Malinois/Support/PrivacyInfo.xcprivacy` against the app's actual behavior and sees `85F4.1` claimed for an app that never displays free disk space to the user. Automated ITMS-91053 validation only verifies that *a* valid DiskSpace code is present, so it does not catch the wrong reason code.
- **Evidence:**
  - `Malinois/Support/PrivacyInfo.xcprivacy:64-76`:
    `NSPrivacyAccessedAPICategoryDiskSpace` → `<string>85F4.1</string>`
  - `Malinois/Services/MonitoringEngine.swift:1683-1689`: reads `.volumeAvailableCapacityForImportantUsageKey` into `freeStorageBytes`.
  - `Malinois/Models/ArmCheck.swift:96-97, 130, 154, 251`: compares `bytes < 1_000_000_000` and emits `"Less than 1 GB of storage is free. If it fills up while armed, new events, photos and clips can't be saved."` (the only consumer of `freeStorageBytes` in the codebase).
  - `tools/release/lib/verify_release.py:57-59`: checks only `CA92.1` for `NSPrivacyAccessedAPICategoryUserDefaults`, not `DiskSpace`.
- **Smallest fix:** Replace `<string>85F4.1</string>` with `<string>E174.1</string>` and update the explanatory XML comment in `Malinois/Support/PrivacyInfo.xcprivacy:68-75`. Optionally also assert `E174.1` for `NSPrivacyAccessedAPICategoryDiskSpace` on the main app bundle in `tools/release/lib/verify_release.py`.
- **Probe that shows it:**
  ```sh
  python3 -I -c '
  import plistlib, pathlib
  p = plistlib.loads(pathlib.Path("Malinois/Support/PrivacyInfo.xcprivacy").read_bytes())
  apis = {x["NSPrivacyAccessedAPIType"]: x["NSPrivacyAccessedAPITypeReasons"] for x in p["NSPrivacyAccessedAPITypes"]}
  assert apis["NSPrivacyAccessedAPICategoryDiskSpace"] == ["E174.1"], apis["NSPrivacyAccessedAPICategoryDiskSpace"]
  '
  ```
  (Fails with `AssertionError: ['85F4.1']`.)
- **When to fix:** **1.14** (1-line fix before building the final archive).

---

#### `gemini-4-neon-3` — Two iPhones of the same model with default (blank) Device labels completely hide each other from 1.14's "Armed on your other devices" Home list, and disarming one erases the other's row on a third device (undocumented to users)

- **Severity:** Medium
- **Who encounters it:** everyday (any owner with two iPhones of the same model who leaves Settings → iCloud → Device label blank, which is the default)
- **Status:** **VERIFIED** (code + `docs/adr/0107:129-130`)
- **What is wrong:** `Heartbeat.listedOnHome(_:)` (`Heartbeat.swift:134-137`) identifies devices exclusively by `event.sourceDevice` (their label string) and excludes any record where `device == DeviceInfo.name` (`Heartbeat.swift:114`). When `settings.deviceLabel` is left blank (default), `MonitoringEngine.refreshDeviceName()` (`MonitoringEngine.swift:1250-1255`) sets `DeviceInfo.name` to the device's marketing model name (e.g., `"iPhone 17 Pro"`). This creates two user-visible failures:
  1. **Mutual invisibility:** Two unlabeled iPhones of the same model never show each other under "Armed on your other devices" on Home, because each filters out the other's `"armed"` records as its own reinstalled records.
  2. **False "not armed" on a third device:** On an iPad viewing two unlabeled iPhone 17 Pros, both collapse into one `"iPhone 17 Pro"` row; disarming *one* of them writes a newer `"disarmed"` record under `"iPhone 17 Pro"`, which removes the row completely even while the second iPhone 17 Pro is still armed.

  This is a documented internal design choice in `docs/adr/0107:129-130` (*"One name is one row: two devices with the same name show as one, the newer, and a device with this device's own name shows none"*), so I flag it here both as a judgement against the design cost and as a concrete UX/documentation gap: **`SettingsView.swift:539`, `README.md`, `SECURITY.md`, and `store/support.html` never tell the user about this**, so an owner with two same-model phones has no way to know why Home shows nothing or disappears.
- **Concrete situation:** An owner has two iPhone 17 Pros (personal and spare) on the same iCloud account with Pro and default blank Device labels. They arm the spare phone in a hotel room, leave, and open Malinois on their personal iPhone 17 Pro expecting to see the hotel phone in "Armed on your other devices". Home shows no section at all. The owner has no idea whether the hotel phone failed to arm, failed to reach iCloud, or was silently hidden because both phones share the default model name.
- **Evidence:**
  - `Malinois/Models/Heartbeat.swift:110-124, 134-137`: `guard let device = event.sourceDevice, device != thisDevice` and `newest[device] = event`.
  - `Malinois/Services/MonitoringEngine.swift:1250-1255`: blank `settings.deviceLabel` falls back to `DeviceInfo.marketingName(forIdentifier: DeviceInfo.modelIdentifier)`.
  - `Malinois/Views/SettingsView.swift:539`: `"Names this device in evidence. Leave blank to use the model name shown."` (no mention of Home's armed-devices list or same-model collisions).
  - `README.md:554-557`, `SECURITY.md:298-300`, `store/support.html`: no mention of the same-model collision/hiding limit.
- **Smallest fix:**
  - *Immediate (1.14):* Update `SettingsView.swift:539` to explain: `"Names this device in evidence and on your other devices' Home screen. If you have two devices of the same model, give each its own label."` Add the same one-sentence caveat to `README.md`, `SECURITY.md`, and `store/support.html`.
  - *Architectural (1.15, judgement):* Add an optional per-installation device UUID field to CloudKit status records (as a backward-compatible schema addition) so `armedOtherDevices` groups by install ID when present and falls back to device name only for pre-1.15 records.
- **Probe that shows it (XCTest for simulator):**
  ```swift
  @MainActor func testSameModelUnlabeledDevicesHideEachOtherAndDisarmCollidesOnIPad() {
      let now = Date()
      var phoneAArm = Event(sensors: [], stateChange: "armed", startDate: now.addingTimeInterval(-120))
      phoneAArm.sourceDevice = "iPhone 17 Pro"
      var phoneBArm = Event(sensors: [], stateChange: "armed", startDate: now.addingTimeInterval(-60))
      phoneBArm.sourceDevice = "iPhone 17 Pro"
      var phoneBDisarm = Event(sensors: [], stateChange: "disarmed", startDate: now)
      phoneBDisarm.sourceDevice = "iPhone 17 Pro"

      // Phone B (also "iPhone 17 Pro") never sees armed Phone A:
      XCTAssertTrue(Heartbeat.armedOtherDevices([phoneAArm], thisDevice: "iPhone 17 Pro").isEmpty)
      // iPad sees only one row when both are armed, and zero rows after Phone B disarms while Phone A is still armed:
      XCTAssertEqual(Heartbeat.armedOtherDevices([phoneAArm, phoneBArm], thisDevice: "iPad Pro").count, 1)
      XCTAssertTrue(Heartbeat.armedOtherDevices([phoneAArm, phoneBArm, phoneBDisarm], thisDevice: "iPad Pro").isEmpty)
  }
  ```
- **When to fix:** **1.14** for documentation (and Settings caption if UI copy is still open); **1.15** for a per-install device ID.

---

#### `gemini-4-neon-4` — `tools/release/lib/verify_release.py` omits `MalinoisEvidence` from `APP_INPUTS`, leaving shared signing/verifier code unverified against the tested commit

- **Severity:** Medium
- **Who encounters it:** uncommon (release-verification / archive-gate integrity on every release since 1.10)
- **Status:** **VERIFIED**
- **What is wrong:** `MalinoisEvidence/` is compiled directly into `Malinois.app` (defining the canonical signed-statement format, digest rules, and bundle verifier logic). Both `tools/release/lib/common.zsh:41` (`APP_SET`) and `tools/release/lib/release_checks.py:10` (`APP_DIRS`) include `MalinoisEvidence`, but `tools/release/lib/verify_release.py:30-31` defines:
  ```python
  APP_INPUTS = ["Malinois", "MalinoisTests", "MalinoisNotificationService", "MalinoisWatch",
                "MalinoisWatchNotificationService", "Malinois.xcodeproj"]
  ```
  Line 180 checks `git diff --quiet <tested> HEAD -- *APP_INPUTS` and lines 182–186 compute the SHA-256 manifest over `APP_INPUTS`. Because `MalinoisEvidence` is absent, edits to `MalinoisEvidence/*.swift` between `--tested` and `HEAD` bypass the archive-equals-tested assertion and are omitted from `release-verification-<v>-<build>.json`.
- **Concrete situation:** A last-minute commit between the tested commit and the archived commit modifies `MalinoisEvidence/EvidenceForm.swift` or `EvidenceBundle.swift` without re-running tests. `verify_release.py` runs during `archive-gate.zsh`, prints `ALL CHECKS PASSED` and `"appInputsEqualTested": true`, and omits every file in `MalinoisEvidence/` from the verification JSON's `sha256` dictionary.
- **Evidence:**
  - `tools/release/lib/verify_release.py:30-31, 180-186`
  - `Malinois.xcodeproj/project.pbxproj:851, 875, 887` (`MalinoisEvidence` synchronized root group compiled into `Malinois`)
  - Contrast: `tools/release/lib/common.zsh:41-42` (`APP_SET` includes `MalinoisEvidence`) and `tools/release/lib/release_checks.py:10` (`APP_DIRS` includes `MalinoisEvidence`)
  - Executed probe: `MalinoisEvidence in APP_INPUTS: False`
- **Smallest fix:** Include `"MalinoisEvidence"` in `APP_INPUTS` when present at either `a.tested` or `HEAD` (so pre-1.10 historical replay tests in `tools/release/test/run-all.zsh` against 1.8.1 still pass where `MalinoisEvidence` did not exist yet). Better yet, share the canonical directory list from `release_checks.py` instead of maintaining three separate lists.
- **Probe that shows it:**
  ```sh
  python3 -I -c '
  import sys
  sys.path.insert(0, "tools/release/lib")
  import verify_release
  assert "MalinoisEvidence" in verify_release.APP_INPUTS, verify_release.APP_INPUTS
  '
  ```
  (Fails with `AssertionError`.)
- **When to fix:** **1.14** (before running `archive-gate.zsh`).

---

#### `gemini-4-neon-5` — Privacy Policy and Support page are still at 1.13 and omit 1.14's new iCloud test records, Watch test relay, local storage keys, and user-facing features

- **Severity:** Medium
- **Who encounters it:** everyday (any user or App Store reviewer reading the Privacy Policy or Help & FAQ linked from Settings and App Store Connect)
- **Status:** **VERIFIED**
- **What is wrong:** `store/PRIVACY_POLICY.md`, `store/privacy-policy.html` (both still dated `15 November 2026`), and `store/support.html` have not been updated for 1.14. Specifically, once 1.14 ships:
  - The Privacy Policy claims under "To your other devices" (`PRIVACY_POLICY.md:99-101`, `privacy-policy.html:149-151`) and "To your paired Apple Watch" (`PRIVACY_POLICY.md:102-109`, `privacy-policy.html:152-159`) that only tamper and disarm alerts are sent — omitting 1.14's test alerts (`TamperEventTestV2` written to private CloudKit, pushed via `malinois-test-v2-sub`, and relayed over WatchConnectivity) and cancelled-countdown alerts.
  - Under "Data retention and deletion" (`PRIVACY_POLICY.md:156-163`, `privacy-policy.html:202-215`), it omits that Malinois removes earlier test-alert records (`TamperEventTestV2`) from private iCloud after each new test (keeping up to 20 earlier record names in local defaults until removed).
  - Under "What the app records, and when" (`PRIVACY_POLICY.md:70-73`), it omits that Home now reads heartbeats to show other armed devices and their battery/charging state.
  - `store/support.html:210-250` ("Alerts and Apple Watch") does not mention 1.14's *Send a test alert* button under "Alerts do not arrive on my other device", does not document Home's "Armed on your other devices" section (or the same-model Device label requirement), and does not mention 1.14's pre-arm check list or "Arm anyway".
- **Concrete situation:** A privacy-conscious user or App Store reviewer taps *Privacy policy* in 1.14, then taps *Send a test alert* (or reads the source on GitHub) and sees `TamperEventTestV2` records created and deleted in iCloud and relayed to the Watch even though the Privacy Policy makes no mention of test records or test alerts.
- **Evidence:** `store/PRIVACY_POLICY.md:3, 70-73, 99-109, 156-163`; `store/privacy-policy.html:56, 121-123, 149-159, 202-215`; `store/support.html:210-250`.
- **Smallest fix:** Update `store/PRIVACY_POLICY.md` and `store/privacy-policy.html` (keeping them in sync, with a new effective date) to cover 1.14's test alerts, `TamperEventTestV2` cleanup, cancelled-countdown alerts, and Home's heartbeat display; update `store/support.html` for 1.14's test alert, Home armed-devices list (with the same-model label tip), and arm check; publish via `publish-pages.zsh` before submitting 1.14.
- **Probe that shows it:** `grep -i 'test alert\|Armed on your other devices' store/PRIVACY_POLICY.md store/privacy-policy.html store/support.html` returns no matches.
- **When to fix:** **1.14** (before App Store submission).

---

### Rare compound and adversarial findings

- **`gemini-4-neon-6` (Low, rare compound, VERIFIED in code, fix in 1.15):** `MonitoringEngine.sendTestAlert()` (`Malinois/Services/MonitoringEngine+TestAlert.swift:63`) guards on `state != .armed` instead of `testAlertPhaseAllowsIt` (`state == .disarmed || state == .guidedAccessCheck`, line 107). Because `TestAlertRow.send()` (`ArmingView.swift:649-651`) dispatches `Task { await engine.sendTestAlert() }` to a later main-actor turn, if the user taps *Send a test alert* and immediately taps *Start countdown* before the task starts (or if anything invokes `sendTestAlert()` during `.arming`, `.calibrating`, or `.triggered`), line 63 passes, lines 70–71 consume the 60-second cooldown in memory and `UserDefaults` (`TestAlert.lastStartKey`), and line 86 (`guard testAlertAttempt == attempt, testAlertPhaseAllowsIt`) then aborts without sending either part. **Smallest fix:** change `guard state != .armed,` at `MonitoringEngine+TestAlert.swift:63` to `guard testAlertPhaseAllowsIt,`. **Probe (XCTest):** put a Pro engine in `.arming` with alerts ready, call `await engine.sendTestAlert()`, and assert `UserDefaults.standard.object(forKey: TestAlert.lastStartKey) == nil` (currently fails because the timestamp is written).

---

### Blind spots in how the app is built, tested, and reviewed

1. **Duplicated target-folder lists in `tools/release/`.** `common.zsh` (`APP_SET`), `release_checks.py` (`APP_DIRS`), and `verify_release.py` (`APP_INPUTS`) each maintain their own list of app directories. That duplication caused `MalinoisEvidence` to be added in two places in 1.10 and missed in `verify_release.py` (`gemini-4-neon-4`). Consolidating them into a single source of truth eliminates this class of drift.
2. **Incomplete `PrivacyInfo.xcprivacy` checks in `verify_release.py`.** `verify_release.py:57-59` verifies `CA92.1` for `UserDefaults` across all four bundles, but does not assert the expected reason codes for `NSPrivacyAccessedAPICategoryDiskSpace`, `NSPrivacyAccessedAPICategorySystemBootTime`, or `NSPrivacyAccessedAPICategoryFileTimestamp` on the main app bundle (`gemini-4-neon-2`).
3. **Release-tool tests only covered 2-digit ADR numbers (`0001`–`0065`).** `test_adr_index.py` had no fixture with a number ≥ `0100`, so crossing 100 ADRs in 1.14 broke both `adr_index.py` and `stage-public.zsh` without failing the release-tools test suite (`gemini-4-neon-1`).
4. **No automated version-header check on `SECURITY.md` or `README.md` during export.** `export.zsh:71-72` rejects `"in development"` in `SECURITY.md` (which catches a draft banner), but does not verify that `SECURITY.md:5` matches the release's `--version` and `--build`, allowing a stale `1.13 (91)` header to ship into a 1.14 public commit.

---

## 3. Wrong claims in the documents

*(Excludes the four corrections already planned for this build per `_REVIEW_PROMPT_OPEN.md`: the README test-alert cleanup sentence, the two `APP_REVIEW_NOTES.md` paragraphs on background mode and "Nothing is written to storage", and the ADR sentence calling countdown the automatic re-arm's only arming screen.)*

| # | Claim | Where it is | Why it is wrong | Suggested wording |
|---|---|---|---|---|
| 1 | `Documentation scope: **1.13 (91)**.` and `This document describes **Malinois 1.13 (91)**.` | `README.md:5`; `SECURITY.md:5` | Both files already describe 1.14's features throughout (arm check, test alert, Home's other armed devices, 5-minute armed retry, armed-session scoping in ZIPs). Because `export.zsh` publishes `SECURITY.md` as written without checking line 5 against `--version`, `SECURITY.md` would ship to GitHub claiming to describe 1.13 (91). | Update both lines to `**1.14 (92)**` before staging 1.14, and have `export.zsh` / `stage-public.zsh` check that `SECURITY.md:5` names `$V ($B)`. |
| 2 | `Effective date: 15 November 2026`; "To your other devices" lists only `"tamper detected"` and `"disarmed"` alerts; "To your paired Apple Watch" lists only `"tamper and disarm alerts"`; "Data retention and deletion" omits test-alert record cleanup. | `store/PRIVACY_POLICY.md:3, 99-109, 156-163`; `store/privacy-policy.html:56, 149-159, 202-215` | 1.14 also sends test alerts (`TamperEventTestV2` in private iCloud + `WatchAlertMessage.Kind.test` over WatchConnectivity), removes earlier `TamperEventTestV2` records on subsequent tests, sends cancelled-countdown alerts through the disarm subscription/relay, and keeps test record names/times locally (up to 20 pending removals on iPhone) and test IDs in the watch's shown-alerts list. | Update the effective date and add concise sentences under "To your other devices", "To your paired Apple Watch", and "Data retention and deletion" covering cancelled-countdown alerts, test alerts (`TamperEventTestV2`), their cleanup on later tests, and the watch keeping test IDs to pair duplicate copies. |
| 3 | `**1.14 (in development):**` | `store/APP_REVIEW_NOTES.md:80` | Accurate during development, but will read stale once 1.14 (92) is archived and submitted to App Review. | Change to `**1.14 (92):**` at submission. |
| 4 | Under *ONE TRIPWIRE USES THE CAMERA TO DETECT*: `"No frames are stored while it is watching; recording begins only when something trips, exactly as with every other tripwire."` | `store/APP_REVIEW_NOTES.md:145-146` | Unlike the charging-camera paragraph at line 135 (already scheduled for correction), this Vision paragraph still says Vision behaves "exactly as with every other tripwire". Since 1.13, when Vision trips on a slow change, Malinois also saves the earlier reference frame it held in memory from minutes or hours before — as `APP_REVIEW_NOTES.md:76-78` and `PRIVACY_POLICY.md:36-38` accurately state. | `"No frames are stored while it is watching; saving begins only when something trips. If Vision trips on a slow change, it also saves the earlier reference frame it was comparing against (held in memory only until then, on this iPhone only) so the owner can see what changed."` |
| 5 | Home's "Armed on your other devices" description omits the same-model device-label caveat. | `README.md:554-557`; `SECURITY.md:298-300`; `store/support.html` (missing section) | Two devices of the same model with blank Device labels share one name, so two same-model iPhones hide each other on Home and collapse into a single row on a third device (`Heartbeat.swift:114-124`). | Add: `"Devices are matched by their Device label in Settings (or their model name when blank), so if you have two devices of the same model, give each its own label for both to appear separately."` |
| 6 | Help & FAQ "Alerts and Apple Watch" / "Alerts do not arrive on my other device" omits 1.14's *Send a test alert*, Home's armed-devices list, and the arm-check list. | `store/support.html:210-250` | Users following the support page after updating to 1.14 are not told they can test alert delivery directly via *Send a test alert*, nor how Home's armed-devices list and arm check work. | Add *Send a test alert* as step 1 under "Alerts do not arrive on my other device", add a short Q&A for "Armed on your other devices" (including the same-model label tip), and mention the pre-arm check list under arming. |
| 7 | Local StoreKit product description omits the Vision tripwire: `"One-time unlock. Evidence backs up to your private iCloud and survives a power-off, alerts reach your other Apple devices, plus both cameras, 5s / until-clear clips, and the sound tripwire."` | `Malinois/Support/Malinois.storekit:13` | Minor (`.storekit` is excluded from release bundles by `verify_release.py:125`), but out of sync with Pro's actual features (`Sound` and `Vision` tripwires). | Update the end to `"...and the sound and vision tripwires."` |
| 8 | Standby App Store Connect notes field is still at `1.8.2` (`"nothing is saved until a tripwire fires"`, `"nothing is stored unless it trips"`, `"ALSO NEW IN 1.8 TO 1.8.2"`). | `store/APP_REVIEW_NOTES_FIELD.md:34, 37, 51, 59-60` | By design not pasted unless App Review asks (lines 3–8), so not a live error — noted as a reminder that if App Review ever requests updated notes, those four lines must be brought forward to 1.14 (including the slow-change Vision frame, signal-loss trigger, iCloud mirroring in background mode, and 1.10–1.14 changes) before pasting. | Keep as reminder; refresh before pasting if App Review ever asks. |

---

## 4. Where you went

### Checked and found sound

- **PIN, Keychain, biometrics, and lockouts** (`KeychainService.swift`, `BiometricBinding.swift`, `PINViews.swift`, `DisarmEntryCoordinator.swift`, `MonitoringEngine+ArmPINCheck.swift`, `MonitoringTripResponder+WrongPIN.swift`):
  - PBKDF2-HMAC-SHA256 with random salt, monotonic `ProcessInfo.systemUptime` lockout clock, fail-closed sealed-Keychain distinction (`waitingForUnlock` / `sealed` never mistaken for "no PIN"), biometric domain-state invalidation when enrolled faces/fingers change, Settings and ARM gates strictly PIN-only (Face ID/Touch ID restricted to read surfaces; deleting a set-aside log requires PIN even after biometric Event Log unlock).
- **Arming flow, Guided Access, covert screen, and REC badge** (`MonitoringArmingFlow+Transitions.swift`, `MonitoringEngine.swift`, `MonitoringEngine+Screen.swift`, `MonitoringEngine+FirstArmBriefing.swift`, `ArmingView.swift`, `ArmedView.swift`, `FirstArmBriefingView.swift`):
  - Single `sessionPhase` state machine; non-suppressible `REC` badge whenever camera is live; `CalibrationReview` card armed with live touch layer and no Cancel button; crash-recovery countdown requires PIN to cancel and has a 90-second crash-loop guard; Guided Access lift is one-shot and cleared on disappear/disarm; `ArmCheck` properly requires "Arm anyway" confirmation only when the log is unreadable or failing writes, and automatic recovery never blocks on a dialog.
- **Write-ahead journal, EventStore, retention, and set-aside logs** (`EventStore.swift`, `ProtectedFile.swift`, `SetAsideLog.swift`, `MonitoringEngine+Retention.swift`):
  - Journal opened strictly as a plain file (`O_NOFOLLOW`), synced before trip response runs; `LogReading` single state machine holds reads/writes cleanly while waiting for first unlock (`waitingForUnlock`) and preserves `madeWhileWaiting` records in memory through unlock reload; separate count budgets (500 incidents / 100 own status / 100 mirrored status) with listed armed-device arm records protected from pruning; byte-cap pruning deletes oldest media only, never log entries, and refuses to overwrite older media to fit an incoming download.
- **1.14 Armed 5-minute check, Heartbeats, Home list, and Test alerts** (`MonitoringEngine+ArmedCheck.swift`, `MonitoringEngine+TestAlert.swift`, `ArmCheck.swift`, `TestAlert.swift`, `Heartbeat.swift`, `HomeView.swift`, `OtherDevicesSection.swift`, `CloudExfiltrator.swift`, `CloudEnrollment.swift`, `MonitoringCloudCoordinator+Transfers.swift`):
  - Strict installation-bound `CloudEnrollment` lease checked before and after async CloudKit operations; backup-off stops new uploads and honors per-record `staysLocal` binding; unverified/missing accounts do not trigger false "couldn't read all of your event log" banners on Home (`pullCouldNotStart`); `OtherDevicesSection.read` runs once per round outside `.scrollingIfNeeded()`, pauses offline and in background, and ignores late offline errors; test alerts never enter any event log, enforce a 60-second cooldown, serialize cleanup of earlier `TamperEventTestV2` records under `isTestRecordName` validation, and propagate/clear full-iCloud quota refusals cleanly.
- **Evidence signing, exporting, and Mac verifier** (`EvidenceSigner.swift`, `EvidenceSignatureFile.swift`, `EvidenceKeyService.swift`, `EvidenceExporter.swift`, `MalinoisEvidence/*`, `MalinoisVerifier/MalinoisVerifier.swift`):
  - Secure Enclave App Attest key chain with Keychain-pinned key history and HMAC-protected limit-removal list; `EvidenceExporter.watch(around:in:)` cleanly scopes 1.14 ZIPs to the event's `armedSession` up to `"disarmed"` while preserving legacy order-based scoping for pre-1.14 entries; `EvidenceBundle.plainFile` verifies `lstat` regular file and regular parent directory (no symlink traversal); `MalinoisVerifier` rejects malformed/ambiguous ZIP layouts before `bsdtar` extraction and compiled cleanly with `swiftc -O`.
- **Apple Watch app and both Notification Service Extensions** (`MalinoisWatch/*`, `MalinoisNotificationService/*`, `MalinoisWatchNotificationService/*`):
  - Both extensions hold zero iCloud entitlements and read no CloudKit records; test alerts (`malinois-test-v2-sub`) are elevated to `.timeSensitive` without incrementing `AlertBurst`; Watch relay deduplicates against iCloud copies by `(kind, eventID)`, drops stale (>10 min) test alerts unshown, and never summarizes test alerts.
- **Build configuration, entitlements, `Info.plist`, and privacy manifests** (`project.pbxproj`, all 4 `Info.plist`, all `*.entitlements`, all 4 `PrivacyInfo.xcprivacy`):
  - Minimum OS targets (`iOS 18.0` / `watchOS 10.0`), `UIBackgroundModes` (`remote-notification` only), Time Sensitive & CloudKit production entitlements, no third-party dependencies, no `URLSession` or analytics calls. Found only the `85F4.1` → `E174.1` disk-space reason mismatch (`gemini-4-neon-2`).
- **Release tooling and documentation** (`tools/release/*`, `README.md`, `_PUBLIC_README.md`, `SECURITY.md`, `_LIVE_APP_STORE.md`, `store/*`, `docs/adr/0047, 0100–0107`):
  - Found the ADR `0100+` staging blocker (`gemini-4-neon-1`), `verify_release.py` missing `MalinoisEvidence` (`gemini-4-neon-4`), stale Privacy Policy and Support pages (`gemini-4-neon-5`), and the document discrepancies in Section 3.

### Could not be checked, and why

- **iOS Simulator execution (`xcodebuild test` / `xcrun simctl`):** `CoreSimulatorService` XPC is refused inside this execution sandbox (`POSIX Code=61 Connection refused`), so no simulator was created or booted and the two Swift XCTest probes (`gemini-4-neon-3` and `gemini-4-neon-6`) were verified by static code inspection rather than executed live. (Per the review prompt, the full 3,002-test suite already passed on iOS 27.0 and iOS 18.0 on `42c2924`.)
- **Live Apple services & physical hardware:** CloudKit Production schema deployment (`TamperEventTestV2` / `malinois-test-v2-sub`), APNs push delivery timing under Focus/Sleep, StoreKit sandbox/production transactions, WatchConnectivity wake latency, physical Guided Access lock-in, camera multi-cam/warm-up behavior, and real `AVAudioSession` speaker routing / microphone indicator behavior cannot be verified from source alone and remain for your on-device TestFlight checks.
- **Live GitHub Pages (`gh-pages`) and App Store Connect portal state:** Only the reference copies in `store/` and `_LIVE_APP_STORE.md` were inspected (no network access to GitHub Pages or App Store Connect).
