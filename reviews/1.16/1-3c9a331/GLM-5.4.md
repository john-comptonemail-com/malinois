What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

Model: GLM-5.4 (openrouter, z-ai/glm-5.4) | Reasoner: glm | Reasoning effort: not shown to me by the harness, so I cannot state it | Date: 2026-12-20 | A short report from a partial review: work was stopped on the owner's instruction; the alerts audit's result arrived afterwards and is included.

# Review of Malinois 1.16 (95): short report

## 0. How far this review got

Nothing was built, run or changed; this was read-only. The review is **partial**.

- **Read closely by me (about 6,000 of the app's 50,600 lines of Swift):** the PIN store and lockout, the disarm entry coordinator, the iCloud account binding (all three files), the event log's removal order, the upload allowance, the five-minute armed check, the Pro gate, the power and proximity tripwires, the settings that leave audit records, the launch routing, the plists and entitlements, the first 968 lines of `SECURITY.md`, parts of `README.md`, the App Store texts, the privacy policy and the review notes. A whole-tree text search was also run for test hooks, crash points, concurrency escapes and logging.
- **Alerts and the watch:** covered by a background audit, not read by me. I re-checked every line of its evidence that this report quotes, and each matched. Its full notes are in `/review/out/_REVIEW_NOTES_glm/alerts-audit.md`.
- **Not read at all:** evidence signing and the Mac verifier (beyond a text search), the camera and capture pipeline, the motion, sound and vision tripwires, the trip responder, the upload coordinator, the arming flow, most screens, every test, every release script, the support page beyond one line, the decision records, and `SECURITY.md` from line 969 on.
- **Background audits:** four were started. Three (documents, evidence signing, release and tests) were refused by the service for credit limits.

So this report can say that the parts it read are sound. It cannot say the release as a whole is.

## 1. For the owner, in plain English

**Overall assessment.** In everything I read, I found no Critical or High defect. The parts of the app that guard the PIN, the disarm pad and the iCloud account behave as `SECURITY.md` says they do. The App Store texts and the privacy policy are within their limits and match the code where I checked. Six findings are below, all Low or Medium: two Medium items need a small change before 1.16 goes out.

**What 1.16 must fix before the App Store:**

- **glm-3:** one sentence in `SECURITY.md`, a published privacy statement that is not true.
- **glm-4:** the wording of the promise that tamper alerts get through a Focus, on the support page and in the README, plus one device check.

**What can wait:** glm-1, glm-2, glm-5 and glm-6.

**Still needed before shipping:** evidence signing, the verifier, the tests and the release scripts have had no read from me. They need one, from another reviewer or a later pass.

| # | Problem | Who meets it | What I would do |
|---|---|---|---|
| glm-4 | On a receiving iPhone in Low Power Mode, tamper alerts may lose their Time Sensitive level and the burst rule. A Focus could then hold them, and a re-upload could sound hundreds of times. Not shown; only a device check settles it. | Uncommon: anyone who keeps Low Power Mode on | Say so in the README and on the support page. Have Home warn while the mode is on. Run the device check. |
| glm-3 | `SECURITY.md` says the watch's alert extension "keeps nothing". It writes down the arrival times of recent tamper alerts. | Anyone reading the security model | Change one sentence and one list item in `SECURITY.md`. |
| glm-1 | When photos and clips pass the 2 GB limit, the only copy of a "sustained activity" capture is removed before older captures that iCloud still holds. | Rare: over 2 GB, with a long handling's captures not yet uploaded | A documented choice. Consider reversing the order later. |
| glm-2 | The cut of the review notes that fits App Store Connect's field stops at 1.8.2, and it is the text to paste if App Review asks. | App Review, if it asks | Bring the cut up to 1.16 before submitting. |
| glm-5 | Someone with the iCloud account can raise a real-looking tamper or "disarmed" alert on every device, and keep real alerts quiet for up to ten minutes at a time. `SECURITY.md` understates this. | Adversarial | Add two sentences to `SECURITY.md`. |
| glm-6 | The watch says "Ready for alerts" for a tamper subscription it knows only by its ID. | Rare: a subscription with the right ID that no longer works | Have the watch check the subscription's shape. |

## 2. The security model

**As the project states it** (`SECURITY.md`, lines 32 to 52 and 656 to 695): Malinois protects the fact and the evidence of tampering on an unlocked iPhone left unattended. The design target is a snoop with no credentials. People holding one of the owner's credentials get bounded outcomes that are listed. A compromised phone is outside the guarantees. The assumptions are Guided Access on with its Side Button option off, a device passcode, and a Screen Time rule against deleting apps.

**Per adversary.** "Read" means I checked it in the code; "audit" means the background audit did and I re-checked the lines quoted; "documented" means the project says so and nobody read the code.

| Adversary | What it detects and records | What it prevents | What it does not |
|---|---|---|---|
| Thief with the armed phone, no PIN | Plug and unplug, and something coming near the top of the screen (read). Motion, touch and a wrong PIN are recorded (documented). | Disarm without the PIN (read). Face ID and Touch ID never disarm (read). Stopping an automatic re-arm needs the PIN (read). No link or intent can open the app to a disarm (read: `Info.plist`). | A forced restart ends the session; the next launch records it (read). Volume buttons can silence the siren if Guided Access leaves them on (documented). A restart clears the wait after wrong PINs (documented; the code line is read). |
| Someone who knows the owner | Wrong PINs are counted, and the count outlives the app (read). | Fast guessing: five wrong entries lock the pad for 30 seconds, doubling to an hour (read). | A person enrolled for Face ID or Touch ID, or with the iPhone passcode, can reset the PIN and verify iCloud (documented; the recovery screen's code not read). |
| Someone with the owner's iCloud account, devices or backup | A different account named makes new records stay on the phone (read). | Evidence going to an account the phone was not verified for: an unreadable verification file gives no upload lease (read). | Cloud copies can be deleted or altered by someone with the account (documented). That person can also raise real-looking alerts on every device (audit: glm-5). Whether a shared bundle can be forged was not reviewed. |
| App Review | | | The texts are within Apple's limits (measured). One background mode is declared (read). See glm-2. |
| The owner on a bad day | A kill or restart while armed is recorded and a re-arm is owed (read). A capture the size limit removes before upload is marked on its event (read). A broken alert subscription is repaired at the next arm (audit). | | Low battery, low storage and a full iCloud are warned about on the arming screen (texts read; the rules that show them only partly read). Low Power Mode may weaken alerts on a receiving phone (glm-4, not shown). |
| Someone handed a shared event, or forging one | | | Not reviewed. |

**Gaps.** Two statements in `SECURITY.md` do not match what the code does (glm-3 and glm-5). The other gap is in this review: the unread parts.

**Recommendations.** Fix the two `SECURITY.md` passages and the Focus wording for 1.16. Complete the review of signing, the tests and the release scripts before submission. Keep the rest of the documents as they are: they state their limits plainly.

## 3. Findings

Everyday and uncommon first, then rare and adversarial.

| ID | Severity | Who | Status | Area | What is wrong | Situation | Evidence | Smallest fix | Test to show it | Fix in |
|---|---|---|---|---|---|---|---|---|---|---|
| glm-4 | Medium | Uncommon | SUSPECTED (only a device shows it; the code facts are read) | Alerts on a receiving iPhone | The Time Sensitive level and the burst rule are applied only inside the alert extension. The push itself carries a fixed sentence and the default sound. If iOS shows a push without running the extension, the alert arrives at the ordinary level and every alert sounds. No document names Low Power Mode. | The owner keeps Low Power Mode on the iPhone they carry, and a Work Focus that does not allow Malinois. The spare phone is handled. The alert is held by the Focus and makes no sound. | The level is set only in the extension: "mutable.interruptionLevel = .timeSensitive" (MalinoisNotificationService/NotificationService.swift:48). The push carries a sound: "info.soundName = "default"" (Malinois/Services/CloudExfiltrator.swift:3396). The only stated exception is "iOS shows without running the extension (it failed, or ran out of time) arrives at the ordinary level." (README.md:536). Home's notification check reads only the notification settings: "let center = await UNUserNotificationCenter.current().notificationSettings()" (Malinois/Services/MonitoringEngine.swift:1784). | Add Low Power Mode to the stated exceptions (README.md:536, README.md:872, store/support.html:222). Have Home's notification check read `ProcessInfo.processInfo.isLowPowerModeEnabled` and say so on that phone. | A device check, since no test can switch the mode: on the receiving iPhone turn Low Power Mode on and set a Focus that does not allow Malinois; send a test alert from another device. If it is held, the finding is confirmed. | The wording in 1.16; Home's line later |
| glm-3 | Medium (a misleading privacy claim) | Adversarial (a reader of the security model) | VERIFIED | `SECURITY.md` and the watch's alert extension | `SECURITY.md` says the watch's alert extension "keeps nothing". The extension writes a record of recent tamper alerts' arrival times, for the burst rule, into its own storage. The extension's own privacy manifest says so. | Anyone who reads the security model is told the watch's extension stores nothing, when it stores those times. | The claim: "extension too, which reads only the push and the watch's list of notifications and keeps" (SECURITY.md:1865) and "nothing. On the watch it" (SECURITY.md:1866). The write: "let quiet = AlertBurst.arriveRecorded(at: now, sounds: !paired && content.sound != nil, defaults: defaults," (MalinoisWatchNotificationService/WatchNotificationService.swift:43) and "defaults.set(stored, forKey: key)" (MalinoisNotificationService/AlertBurst.swift:126). The manifest is honest: "AlertBurst keeps the arrival times of the last tamper alerts, so the rest of a" (MalinoisWatchNotificationService/PrivacyInfo.xcprivacy:25). | Replace "and keeps nothing" (SECURITY.md:1865-1866) with "and keeps one short record of its own: the times of the last tamper alerts that reached it, for the burst rule". | None (a wording change). | 1.16 |
| glm-1 | Low (a documented design choice, argued here) | Rare compound | VERIFIED | 2 GB media limit | The limit removes flood media first, whether or not it has reached iCloud, before synced media that iCloud still holds. | A long handling fills the log with photos while the phone is offline. The log passes 2 GB. The flood's photos, the only copies, go first; an old synced event's photos, which iCloud holds, stay. | "pass { $0.isFlood }" (Malinois/Services/EventStore+FullLog.swift:133), then "pass { $0.isSynced && !neverUploaded.contains($0.id) }" (Malinois/Services/EventStore+FullLog.swift:134). The project states the order: "Order of loss: coalesced flood media first (synthetic noise), then synced media" (Malinois/Services/EventStore+FullLog.swift:105). The event is marked: "events[idx].mediaDiscarded = true" (Malinois/Services/EventStore.swift:1569). | Take unsynced flood media after synced media, in the third pass. | XCTest on the pure function: one older unsynced flood of 900 bytes and one newer synced event of 900 bytes, budget 1,000. `evict` holds the flood's id today. | Later, or state it as a limit |
| glm-2 | Low | Adversarial (App Review) | VERIFIED (the file); the live field is not checkable | Review notes | The text prepared for App Store Connect's 4,000-byte field was last brought up to date for 1.8.2. The full notes have a 1.16 entry. | App Review asks about a 1.16 feature and the owner pastes the cut, which ends at "ALSO NEW IN 1.8 TO 1.8.2". | "Prepared for 1.8 (BACKLOG 140, the owner's" (store/APP_REVIEW_NOTES_FIELD.md:10); "last brought up to date for 1.8.2, is updated from them if App Review asks" (store/APP_REVIEW_NOTES.md:27); "**1.16 (95):** while the camera is still running" (store/APP_REVIEW_NOTES.md:99). | Cut a fresh version from the full notes before 1.16's submission, and count its bytes. | None: compare the two files. | Before 1.16's submission |
| glm-5 | Low | Adversarial | VERIFIED (the behaviour and the document's wording); not run on a device | Alerts and `SECURITY.md` | The tamper and disarm subscriptions fire on any new record of their type, whoever wrote it. `SECURITY.md` says a made-up record only "buys distraction in the log". It also raises a real-looking alert on every device, and one record every two and a half minutes keeps a burst going, so real tamper alerts in that time are quiet but for one each ten minutes. | Someone with the iCloud account writes a false tamper record. Every device and the watch show "Tamper detected on your device." | "predicate: NSPredicate(value: true)," (Malinois/Services/CloudExfiltrator.swift:3390) with "options: [.firesOnRecordCreation])" (Malinois/Services/CloudExfiltrator.swift:3392). The burst timing: "static let gap: TimeInterval = 150" (MalinoisNotificationService/AlertBurst.swift:26) and "static let reminder: TimeInterval = 600" (MalinoisNotificationService/AlertBurst.swift:28). The document: "Insertion buys distraction in the log" (SECURITY.md:807). | Add to SECURITY.md:807 that a made-up tamper or disarm record also raises the alert on every device, in the same words as a real one, and that a steady stream of them keeps real alerts quiet but for one each ten minutes. | None new: `AlertBurst`'s tests already pin the rule. | Later |
| glm-6 | Low | Rare compound | VERIFIED (the two lines quoted) | The watch's status screen | The watch looks for the tamper subscription's ID and nothing else. A subscription with that ID which does not let the extension run, or fires on nothing, still gives "Ready for alerts". An iPhone repairs it at its next arm. | A subscription made by an old version, or changed in shape by someone with the account. The watch says alerts are ready; none arrive until the iPhone's next arm. | "let found = subscriptions.contains { $0.subscriptionID == WatchAlertStatus.tamperSubscriptionID }" (MalinoisWatch/WatchAppDelegate.swift:246), against the iPhone's stricter rule "return !stored.mutable || stored.body.map(retiredSubscriptionBodies.contains) == true" (Malinois/Services/CloudExfiltrator.swift:3418). | Have the watch answer "found" only when the subscription has the right type and asks for mutable content; otherwise "missing". | A unit test of the watch's cloud check: a listing with the tamper ID and mutable content off should answer missing, not found. | Later |

## 4. The documents: the claims that are wrong

- **The watch's alert extension stores nothing.**
  - Claim: "extension too, which reads only the push and the watch's list of notifications and keeps" (SECURITY.md:1865), "nothing." (SECURITY.md:1866).
  - Verdict: **contradiction**. The code and the extension's own privacy manifest say otherwise (glm-3).
  - Evidence: MalinoisWatchNotificationService/WatchNotificationService.swift:43; MalinoisNotificationService/AlertBurst.swift:126.
  - Wording: "…which reads only the push and the watch's list of notifications, and keeps one short record of its own: the times of the last tamper alerts that reached it, for the burst rule."
- **Tamper alerts get through a Focus.**
  - Claim: "3. A tamper alert is Time Sensitive (1.6 and later): it gets through a Focus or Sleep" (README.md:872). Also "Tamper alerts are Time Sensitive, so they get through Focus and Sleep." (store/support.html:222).
  - Verdict: **overclaim, SUSPECTED**. The level depends on the alert extension running. The README names only failure and timeout as exceptions (README.md:536). Low Power Mode may be another. Only a device check settles it (glm-4).
  - Evidence: MalinoisNotificationService/NotificationService.swift:48; Malinois/Services/CloudExfiltrator.swift:3396.
  - Wording: "A tamper alert is Time Sensitive (1.6 and later), so it gets through a Focus or Sleep. One exception: an alert that iOS shows without running Malinois's alert extension (it failed, ran out of time, or Low Power Mode was on) arrives at the ordinary level."
- **A made-up record only distracts.**
  - Claim: "Insertion buys distraction in the log" (SECURITY.md:807).
  - Verdict: **underclaim** (glm-5).
  - Wording: "Insertion buys distraction in the log and a real-looking alert on every device, not reach into the on-device record. A record every two and a half minutes keeps real tamper alerts quiet but for one each ten minutes."

No other claim in the parts I read is wrong, stale, or stronger or weaker than the code. Two items are not checkable from this folder:

- **The live review-notes field.** The documents say it still holds the text of the first approval. Only App Store Connect can settle that.
- **The App Store screenshots.** The listing says the Event Log's and the watch's three will be retaken on the TestFlight build. The Event Log picture in this folder is the old capture.

Measured, all within Apple's limits:

| Field | Limit | Measured |
|---|---|---|
| Name | 30 | 30 |
| Subtitle | 30 | 24 |
| Promotional text | 170 | 165 |
| Keywords | 100 | 94 |
| Description | 4,000 | 3,998 |
| What's New (1.16) | | 285 |
| Review notes, the cut between the markers | 4,000 bytes | 3,898 bytes (3,937 with double line breaks) |

- **The README's first screen** gives a fair picture of what Malinois is and what it needs: Guided Access, codes of their own, and what a forced restart does.
- **The privacy policy** matches its HTML page (a word-for-word comparison, apart from the header and formatting). The heartbeat's fields and the device label match the code.
- **The review notes** let a reviewer reach the main features without iCloud.

## 5. Tests

I read no test. By a text count, the suite holds 4,098 test functions in 269 files, 109,115 lines.

- **Missing tests worth most:** the one named under glm-1, which pins the order of the media limit, and the one under glm-6.
- **Not assessed:** whether tests drive the real path, whether any only read source text, timing-sensitive tests, and state leaking between tests.

## 6. What I checked and found sound

**Read by me:**

- **PIN storage.** PBKDF2 with a 16-byte salt: "private static let pbkdf2Iterations: UInt32 = 120_000" (Malinois/Services/KeychainService.swift:49). Stored for this device only: "attrs[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly" (Malinois/Services/KeychainService.swift:733).
- **Lockout.** Five failures, then 30 seconds doubling to an hour: "private static let failuresBeforeLockout = 5" (Malinois/Services/KeychainService.swift:50), "return min(30.0 * pow(2.0, extra), maxLockoutDelay)" (Malinois/Services/KeychainService.swift:492), "static let maxLockoutDelay: TimeInterval = 3600" (Malinois/Services/KeychainService.swift:496). A sealed Keychain is never read as a wrong PIN: "guard pinPresence == .present, rateLimitReadable, lockoutRemaining() == 0 else { return .notChecked }" (Malinois/Services/KeychainService.swift:385).
- **Disarm is PIN-only.** "case .log, .test: true" and "case .settings, .arm: false" (Malinois/Views/HomeView.swift:98-99); "var allowBiometrics: Bool = false" (Malinois/Views/PINViews.swift:680); the armed screen opens with "PINEntryView(title: "Enter PIN to disarm", onSuccess: {" (Malinois/Views/ArmedView.swift:55).
- **An automatic re-arm cannot be cancelled without the PIN.** "guard !armWasAutoRecovered else { return }" (Malinois/Services/MonitoringArmingFlow+Transitions.swift:212).
- **The 14-day PIN check.** "nonisolated static let armPINCheckInterval: TimeInterval = 14 * 86_400" (Malinois/Services/MonitoringEngine+ArmPINCheck.swift:17).
- **iCloud account binding.** A late answer gives no lease: "guard generation == identityGeneration else { return (.stale, nil) }" (Malinois/Services/CloudExfiltrator.swift:1098). An unreadable file gives no lease: "guard !account.isEmpty, load() else {" (Malinois/Services/CloudEnrollment.swift:145).
- **Stated limits match the code.** "static let maxAuditEvents = 100" (Malinois/Services/EventStore.swift:154); "nonisolated static let maxMirroredAuditEvents = 100" (Malinois/Services/EventStore.swift:158); "nonisolated static let maxMediaBytes: Int64 = 2_000_000_000" (Malinois/Services/EventStore.swift:166); "var uploadAllowanceBytes: Int64 = 1_000_000_000" (Malinois/Services/MonitoringEngine.swift:1110); "var heartbeatInterval: TimeInterval = 300" (Malinois/Services/MonitoringEngine.swift:2620).
- **No other way in.** `Info.plist` declares one background mode, "remote-notification" (Malinois/Support/Info.plist:58), and no URL scheme, universal link, intent or widget.
- **Test hooks stay out of Release.** Each one I found sits inside a DEBUG block, for example "spikeSection   // development previews/seeders, and item 14's probes with SPIKE14" (Malinois/Views/SettingsView.swift:124), inside "#if DEBUG" (Malinois/Views/SettingsView.swift:1091).
- **Pro.** Every install has Pro while Early-Access is open: "nonisolated static let earlyAccessProgramOpen = true" (Malinois/Services/ProEntitlements.swift:52).
- **Logging.** No `print` calls. Error text is logged as private; only counts and error codes are public.
- **Crash points.** None in release paths: the only `preconditionFailure` is a debug check that a value is used on its own queue (Malinois/Services/EventStore.swift:4238).
- **Secrets.** None found. The team ID in the Xcode project is the expected one.
- **Permissions texts.** The camera, microphone, Face ID and add-to-Photos texts in `Info.plist` match what the code does. There is no motion text, which is right: the motion sensors need no permission.
- **The verifier's `--root` result.** Seen in a text search only: "static let notCheckedVerdict = "NOT CHECKED AGAINST APPLE"" (MalinoisVerifier/MalinoisVerifier.swift:392). The logic was not read.

**Reported by the alerts audit (I did not re-check these lines):**

- A damaged burst record cannot silence alerts for good; a time in the future or not a number makes the next alert sound.
- A crash or a timeout in an alert extension does not lose the alert: the system shows the push as sent.
- Nothing is built from record fields. A lock screen or watch face shows a fixed sentence, with no photo, device name or owner name.
- The direct link to the watch cannot be injected, and it carries only the iPhone's own events.
- Turning Cross-device alerts off needs a fresh device-owner authentication.
- Another device's alert while this phone is armed goes to Notification Center only.

## 7. What I could not review or verify

- **Evidence signing, the shared ZIP and the Mac verifier**, including whether a bundle can be forged or pieced together.
- **The tests and the release scripts.**
- **The siren and where its sound goes**, the camera and capture pipeline, and the motion, sound and vision tripwires.
- **The alerts and watch code beyond the quoted lines.** The audit could not settle by reading:
  - whether iOS launches the alert extension in Low Power Mode (glm-4);
  - whether a relayed alert posted before the watch app was ever opened is marked shown without being shown;
  - whether a stalled post in the watch's inbox could hold later alerts;
  - how many queued alerts iOS keeps while a watch is away for days.
- **`SECURITY.md` from line 969 on**, the decision records and the support page.
- **An older version installed over 1.16.** `SECURITY.md` does not say what that does to 1.16's records, and this folder has no 1.15 source. A device check would settle it: install 1.15 over 1.16, arm and disarm, reinstall 1.16, and see whether records written by 1.16 keep their fields.
- **The 15-second default countdown** and the **500-incident limit**: stated in the documents, not found in the code by me.
- **Real devices, iCloud, the paired watch and App Store Connect**, which only the owner can check.

Notes are in `/review/out/_REVIEW_NOTES_glm/`: `core-reading-notes.md` and `alerts-audit.md`.
