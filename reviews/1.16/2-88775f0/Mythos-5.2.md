What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

Claude Mythos 5.2 (`claude-mythos-5-2`), reasoning effort max when the review began (the harness lowered it while the helpers' results were merged). Eight cold-start helpers of the same model read parts of this folder; I walked neon-1 myself and re-read every line a finding cites.

# The outside look at build 96 of Malinois 1.16 (`88775f0`)

## Verdict

**Ready for build 96's archive from `88775f0`.**

Nothing High, nothing everyday. One finding is uncommon, and it sits inside mythos-1's stated limit: it changes who meets that limit, not whether the words are true (mythos-b96-1). Everything else is a rare compound case, an adversarial one, or a weakness in a test or a document that no user meets.

Nothing was run: no test, build, script, mutation or git. Counts were taken with `grep`, `sed -n` and `wc` on the folder's files. Every "fails" and "passes" below is by reading.

## Findings

### mythos-b96-1. With Camera off or Single photo, a carried phone's trips become a flood in about a second, or about ten, so mythos-1's limit is met by nearly every such carry (uncommon; SUSPECTED for the times)

This is a case under a stated limit. I report it because it is wider than the page the deferral was ruled on, not because a sentence is untrue.

- **What is stated.** "phone carried without pause until its trips become a flood, that then loses every network and is still being" (`SECURITY.md:1598`). The design page puts the case at "a phone carried on for a minute or more, then out of every network and" (`docs/design/flood-lost-network.md:125`).
- **What the code does.** The only wait between two Motion trips of a carried phone is the capture.
  - Motion is read at "manager.deviceMotionUpdateInterval = 1.0 / 20.0   // 20 Hz" (`Malinois/Monitors/MotionMonitor.swift:207`).
  - Each response's end re-arms it at once, with the pose it has then: "hasTripped = false" (`Malinois/Monitors/MotionMonitor.swift:427`), reached from "reArm()" (`Malinois/Services/MonitoringTripResponder+Responses.swift:739`).
  - The only waits in a trip's handling are behind "if settings.isEnabled(.camera) {" (`Malinois/Services/MonitoringTripResponder+Responses.swift:618`).
  - A flood is more than ten trips of one tripwire in 60 seconds: "nonisolated static let floodTripThreshold = 10" (`Malinois/Services/MonitoringTripResponder.swift:103`).
- **The times, by reading** (estimates from those waits):

  | Capture setting | One trip's handling | The flood's onset (the eleventh Motion trip) |
  |---|---|---|
  | Camera off | no wait | after about a second of movement |
  | Single photo | about 1 s | after about ten seconds |
  | 3-second clip (the default) | about 4 s | after about 40 s |
  | 5-second clip | about 6 s | about a minute |
  | Until clear | trips fold into the clip | never by Motion alone |

- **Who meets it.** Alert or Stealth, *Alarm on suspected attack* on, Camera off or Single photo, and a phone carried out of every network: most plainly the Wi-Fi-only spare phone of README's own setup, taken out of the house. With those two capture settings the flood has begun before the phone leaves the Wi-Fi's range, so the trip-time rule never gets its turn and no lost-network siren sounds while it is carried.
- **What still holds.** The owner's reason for deferring holds on Pro: the ten single trips and the onset went up while the network was there. On the free tier nothing is sent, and in Alert or Stealth this siren is the whole response. The alarm does come later in more cases than the words say (mythos-b96-18).
- **To settle it.** The engine's part with the XCTest in the appendix (A1), which should pass on the code as it is; the real times on a phone: Camera off, Stealth, arm, pick it up and walk ten steps, disarm, and read the Event Log for ten Device motion events and one sustained-activity record inside the first two seconds.

No other finding is everyday or uncommon.

## One line each: rare compound and adversarial, below High

- **mythos-b96-2** (rare compound; SUSPECTED). A download that is landing while iCloud's "none" is handled is still marked lost, and its photo then joins the record under the mark. The file is stored and its room measured before the record names it: "guard let stored = await eventStore.store(staged.media, ext: staged.ext) else { return .notKept }" (`Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:904`), "let space = await room(for: stored.filename)" (`:910`), "current.mediaFilename = stored.filename" (`:935`). It needs a clean-up's deletion between the download's fetch and the check's question. Test A2.
- **mythos-b96-3** (rare compound; SUSPECTED). A look made while the removed file's deletion is still queued ends the check unmarked, and the file then goes. The size limit drops the names, then "persist()" (`Malinois/Services/EventStore.swift:1578`) and "deleteMediaNames(names)   // after the checkpoint (34.H4): references drop before files" (`:1579`) on the file queue, while `holdsACameraFile` looks from the main actor. It needs a copy from before the removal written back in that window; I found no shipping writer of one. Test A3.
- **mythos-b96-4** (adversarial; VERIFIED by reading). A look that fails every time keeps the check owed and tells no one, and twenty such records hold back every newer check: the batch is ".prefix(Self.discardCheckBatchSize))" (`Malinois/Services/MonitoringCloudCoordinator+CloudCopies.swift:212`) of the oldest. `ProtectedFile.look` answers `.notKnown` for any error but "no such file" ("return .notKnown", `Malinois/Services/ProtectedFile.swift:37`), which on a phone I can only see coming from an edited backup.
- **mythos-b96-5** (rare compound; SUSPECTED). A microphone that is allowed and still never starts shows only as the Calibrated card's summary row, which sits below the notices on a card that cannot be scrolled; on the smallest phone with two notices, or at the largest text, the row may be below the screen. That would make "armed session and then stays down for 30 seconds leaves a status entry (1.6), while one that never started shows" / "only on the Calibrated card; so does a motion stall, which Malinois restarts" (`SECURITY.md:556`, `:557`) untrue there. Test A4.
- **mythos-b96-6** (rare compound; SUSPECTED on iOS's side; older than the round). Settings' two ways of asking for notifications are not held back under Guided Access, where Home's is: "guard !guidedAccessEnabled else { return false }" (`Malinois/Services/MonitoringEngine.swift:190`) against "Button(Self.notificationsAllow) { allowNotifications() }" (`Malinois/Views/SettingsView.swift:755`). Only a phone settles whether iOS records an unseen request as a refusal: a never-asked install, Guided Access on, Settings, iCloud, Allow, then read the row.

- **mythos-b96-22** (rare compound; SUSPECTED; outside the stated limit's order). With Camera off, a flood can also form *after* the loss and still escape: the trip-time rule needs "offlineFor >= offlineBlipFilter" of 2 seconds (`Malinois/Services/MonitoringEngine+Jamming.swift:122`), and with no capture the ten single trips and the onset can all end inside those 2 seconds, after which every trip is merged. It needs the pickup within about a second of the loss. Test A6.

## One line each: the release tools (no user meets them)

- **mythos-b96-7** (SUSPECTED). A signing setting in git's config (`commit.gpgSign` with a named key) would still put a signature block on the public commit, and the read-back keeps only two kinds of line: "lines=(${(f)"$(git cat-file commit "$1" | sed -n -E '/^$/q; /^(author|committer) /p')"})" (`tools/release/lib/common.zsh:572`). The commit is "git -c core.hooksPath=/dev/null commit -q -m "$1" || stop "the public commit failed (above)"" (`tools/release/lib/common.zsh:563`), with no `--no-gpg-sign`. The tools' own fixtures switch signing off for themselves (`tools/release/test/test_ios18_evidence.py:131`). Test A5.
- **mythos-b96-8** (VERIFIED by reading). The pages' commit message is the caller's and nothing reads it back: "[[ -n $MESSAGE ]] || stop "--message <the gh-pages commit's message> is required"" (`tools/release/publish-pages.zsh:44`). A `Co-Authored-By:` line typed into `--message` would go out under "- **A public commit names only the owner's public name and address.** The stage's commit and the pages' are made" (`tools/release/README.md:27`).

## One line each: tests

- **mythos-b96-9** (SUSPECTED). Two mutations of neon-1 that its four tests would not see (appendix M1, M2): a receipt noted where the comment says "nothing landed is noted", and a folder or a link under a camera name counted as "here".
- **mythos-b96-10** (SUSPECTED). The alerts caption is the one of the four places no XCTest compares whole: "XCTAssertTrue(SettingsView.alertsCaption.hasSuffix(" until its own switch is off. " + Self.otherDevicesCaption" (`MalinoisTests/Item276ScreensWordsTests.swift:67`). Build 95's sentence can stand beside build 96's and every XCTest passes; the release list catches it at the archive. Mutation M3.
- **mythos-b96-11** (SUSPECTED). `_UNDO/undo_276f5b.py` 15 removes a line no screen reads any more, so its two named tests cannot fail under it: the tap already counts at "armICloudSavesOut.insert(generation)" (`Malinois/Services/MonitoringEngine.swift:2889`). Run it against `testWhileTheARMTapsICloudChecksAreOutTheListSaysCheckingICloud` and `testTheCountdownSaysCheckingICloudToo`.
- **mythos-b96-12** (SUSPECTED). No test reads the countdown for the *absence* of "Checking iCloud…" (mutation M4), and the `pro` term of the empty Event Log's rule has no test that can see it go (mutation M5).
- **mythos-b96-13** (VERIFIED by reading). `testTheLineIsWholeAndFollowsInEveryPhase` still lays its screens out in the countdown ("let screens = try layOutAtBothSizes(arming(rig))", `MalinoisTests/Item276ScreensFixesBuildTests.swift:1745`) and reads `frames[ScreenCapture.line]` after the change to calibration, so the stale place part 7 removed from one test can still reach this one. Two more tests of the class have the same shape for the notices' words: `testTheCardShowsEveryNoticeWholeAtTheLargeTextSizesOnTheSmallPhone` ("let frame = try XCTUnwrap(screen.recorder.frames[notice], "\(notice) at \(size)")", `:1299`) and `testTheCardShowsTheUnansweredMicrophoneLineWholeAtTheLargeTextSizes` (`:2053`), both laid out in the countdown and read at the card. Mutation M6 settles which way the first fails.
- **mythos-b96-23** (VERIFIED by reading, and by the owner's count). `_UNDO/undo_276f5a.py` 70 names five tests ("[ROUND_LINE, ROUND_STOP, LINE_CAL, LINE_PAD, LINE_COUNTDOWN]),", `_UNDO/undo_276f5a.py:189`) and only the two that measure a height can see it; the other three check the line's place alone, and a cut line stays where it was. "5 run, 2 failed" agrees.
- **mythos-b96-14** (VERIFIED by reading). The tools' tests have no case that fails if `public_commit` loses `-c core.hooksPath=/dev/null`, and none that runs the pages' commit under other variables: its only guard is a search of two scripts' text (`tools/release/test/run-all.zsh:1750`).

## One line each: documents

- **mythos-b96-15** (VERIFIED). README, two clauses this round added. "removed before it uploaded also reads green once its record is in iCloud; its screen says the" (`README.md:1171`) is not so for a capture one of whose files had landed, which `SECURITY.md:1313`-`1315` states as a limit. "from iCloud; whether its photo or clip reached iCloud shows there only when you download it." (`README.md:1173`) is not so for a capture marked lost: another device shows the loss with no download ("if current.mediaDiscarded == true {", `Malinois/Views/EventDetailView.swift:252`).
- **mythos-b96-16** (VERIFIED). SECURITY.md still says Home's line is "notifications" line (shown only once another device's evidence has arrived, hideable, mirrored" (`SECURITY.md:1831`); the code also shows it once verified: "return cloud.enrollment.enrolledAccount != nil   // its durable grant (item 155's A11)" (`Malinois/Services/MonitoringEngine.swift:197`). Older than the round, but it contradicts the route mythos-2's words give.
- **mythos-b96-17** (VERIFIED). The round's stated reason is not exact: "/// only then does Malinois ask it for notifications (BACKLOG 286's mythos-2; the owner, 2026-12-20: "Approve as" (`Malinois/Views/OnboardingViews.swift:261`). Settings' Allow asks with a PIN and no verification ("if entitlements.proActive, let notificationStatus {", `Malinois/Views/SettingsView.swift:743`). The same reason is in `Malinois/Views/SettingsView.swift:60`, `store/APP_STORE_LISTING.md:124` and `tools/release/readme-edits/1.16.json:46`. None of the four in-app sentences says "only", so none is untrue.
- **mythos-b96-18** (VERIFIED). The stated limit is narrower than the code, harmlessly. "declines while Motion keeps tripping and is not made again once the phone comes to rest. So in Alert or Stealth, a" (`SECURITY.md:1597`): the check *is* made again 0.05 s after every later return to armed ("max(debounce - offlineFor, 0.05)", `Malinois/Services/MonitoringEngine+Jamming.swift:81`), so a later trip of another tripwire, merged into the flood more than ten seconds after the last Motion trip, sounds the alarm. Siren mode misses the lasting alarm too, which the design page says and SECURITY.md does not. The public README's row (`tools/release/readme-edits/1.16.json:38`) still gives the trip rule with no flood exception.
- **mythos-b96-19** (VERIFIED). The support page keeps the promise this round took out of the listing: "<p>In Siren mode the siren plays from the iPhone’s own speaker, even with headphones, AirPods or a" (`store/support.html:371`), and so does `store/APP_REVIEW_NOTES.md:283`.
- **mythos-b96-20** (VERIFIED). Two SECURITY.md sentences of the round are inexact, harmlessly. `SECURITY.md:372`'s "asks again each time it comes back to the front" leaves out the minute's wait after a failed try ("if let lastFailure, now().timeIntervalSince(lastFailure) < retryAfter { return }", `Malinois/Services/EvidenceSigner.swift:338`). `SECURITY.md:579`'s save "refused for another reason, says nothing" leaves out the reset's recovery ("if failure.reset { handleEncryptedDataResetIfNeeded() }", `Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:1032`).
- **mythos-b96-21** (VERIFIED). `docs/design/files-no-other-copy.md` was edited four lines below a sentence the round's own ADR correction contradicts: "never uploaded is not marked lost, unless its record is past its armed session's allowance, which is marked lost at" (`:54`). Its test count is 34 (`:118`); the class has 38 with neon-1's four. The fixed empty-log test's comment (`MalinoisTests/Item276CutBackTests.swift:428`) names a cause the code does not have: the stand-in answered "not complete" in the old rig too.

## What I checked, by the prompt's five questions

### 1. neon-1's paths

Every path through `resolveDiscardCheck` (`Malinois/Services/EventStore.swift:2430`-`2449`) reads right.

| Case | What happens | Sync state | Other devices | Download offer here |
|---|---|---|---|---|
| iCloud has a file, or a receipt stands | receipts become `known + landed`; the check ends | as it was | unchanged | stays, for a file not here |
| Neither, a photo or clip here | "break    // a photo or clip of it is here again (neon-1): nothing lost, and nothing landed is noted" (`:2439`); the check ends | as it was | learn no loss | only for a file still missing, on a synced record |
| Neither, none here | "events[idx].mediaDiscarded = true" (`:2441`); a synced record reopened | pending | learn the loss | removed |
| Neither, a look failed | "return   // a look failed: no loss claimed, and the check asked again at the next pass" (`:2437`) | as it was | unchanged | unchanged |

- **A Both capture with one camera's file:** any plain file among `storedCameraNames` answers true ("case .plainFile: return true", `:2460`); the other file's loss is not marked, which is the stated limit at `SECURITY.md:1313`-`1315`.
- **Only the still:** not counted; the loop is over "for name in event.storedCameraNames {" (`:2457`).
- **A link or a folder at the path:** not counted ("case .nothing, .notAPlainFile: continue", `:2462`); no test pins it (mythos-b96-9).
- **A stale copy written back:** its names lead to nothing, so the capture is marked, as `Item166ReviewTests.testAStaleWriteKeepsTheCheckOwed` shows; that test's helper drains the file queue first, so it does not race.
- **A partial write or a reused name:** a download names its file only after the file is stored (`Transfers.swift:904`, `:957`), a late camera file is refused while the check is owed ("event.mediaDiscardUnchecked != true else { return false }", `Malinois/Services/EventStore.swift:2878`), and names are UUIDs.
- **A look that fails every time:** bounded. A sweep earns a follow-up pass only on a transient failure ("guard remaining > 0, let transient, online,", `Malinois/Services/MonitoringCloudCoordinator+PendingSweep.swift:36`), so it is one question of iCloud per sweep and no loop. Nobody is told (mythos-b96-4).
- **Did an older path change?** No. A record that names no camera file, the usual removal, answers false and is marked as before.

**Can a capture that is truly gone now go unmarked for good?** Yes, in one way that matters, and it is inside stated limit 1. With the record synced, build 96 leaves the downloaded-back photo as the only copy and still counts it as one iCloud has ("isSynced: $0.cloudSyncState == .synced && $0.filesStayOnThisPhone != true,", `Malinois/Services/EventStore.swift:1506`). The phone in neon's case is at the size limit by the case's own premise, so that photo is among the next files to go, unmarked, with a download that finds nothing. That is the outcome `SECURITY.md:1300`-`1301` and `docs/design/files-no-other-copy.md:175`-`176` state, so it is no finding under the owner's rule. The owner should know what changed: build 95's wrong mark reopened the record, and its upload sent the photo again, since the upload asks only "guard let url, !receipts.contains(token), event.filesStayOnThisPhone != true else { continue }" (`Malinois/Services/CloudExfiltrator.swift:797`). The mark then hid the download on every device, so that copy was out of reach in the app. The other two ways are mythos-b96-3 and, for a capture that is here and still marked, mythos-b96-2.

The four tests fail under `_UNDO/undo_286e.py` 1 to 8 as the list names, and pass as the code is. They call `resolveDiscardCheck` on the store; the sweep's own path is `Item166ReviewTests`'.

### 2. mythos-2's words against the app

Each of the four sentences is true, as steps that work and as a sufficient condition.

- **One request in the iPhone app** (`Malinois/MalinoisApp.swift:235`), three callers: Home's offer, Settings' Allow, and the Cross-device alerts switch turned on.
- **A PIN on every path:** Home shows only with a PIN, and Settings opens only behind Home's PIN pad.
- **Verified access:** needed for Home's offer and for the Event Log to fill, not for the alert to show. README says so: "iCloud → Verify iCloud access*. Until it is verified, that device can show alerts, but its" (`README.md:879`).
- **The order** (PIN, verify, allow) is the app's: the Verify step comes only after PIN setup.
- **The watch:** opening it registers and asks permission (`MalinoisWatch/WatchAppDelegate.swift:160`, `:164`). The three rewritten sentences say only "open it once" of the watch, where build 95's said "allow notifications" of every device. Not untrue: the step leads straight to the question.
- **The documents agree,** except mythos-b96-16. The public README's "find" text occurs once in `_PUBLIC_README.md` (line 34).
- **`release-checks.json`:** each of the six new lines is a whole literal of the app's sources (`Malinois/Views/PaywallView.swift:177`, `:178`; `Malinois/Views/OnboardingViews.swift:265`, `:266`, `:378`; `Malinois/Views/SettingsView.swift:61`). The two new "gone" texts are in no shipped source, and no two neighbouring literals can make either.
- **Screenshot 5:** I viewed the 6.9-inch capture and its headline image; a helper viewed all four. The row reads as `PaywallView.swift:177`-`179`, and the last line shows whole above "Support Malinois".
- **For the owner's eye:** in build 96 the trial welcome cannot show (`Malinois/Services/ProEntitlements.swift:52`), so its row is in the binary and on no screen.

### 3. The tests under their undos

All of part 6's tests and part 2's fail under their undo for the reason they name, and pass as the code is.

| Undo | Why the test now sees it |
|---|---|
| `undo_276f3a.py` 22 | -30 is over the default -50 plus Medium's 14; the old -44 was under it |
| `undo_276f5a.py` 31 | opened under Guided Access, the notice's handler reaches the offer; teardown resets the stand-in (`MalinoisTests/Item276ScreensFixesBuildTests.swift:47`) |
| `undo_276f5a.py` 70 | the line's height is measured against an unlimited label |
| `undo_276f5b.py` 17 | the recorder's `shown` forgets a text that has gone, so the new wait can come true |
| `undo_276split.py` 34 | with the lease asked for, no pull of the unverified install starts |
| `undo_281.py` 2 | the needle ": certified under the root certificate given, as of " fits the KEYS line alone |
| `undo_276f2.py` 18 | the prefix "iCloudMediaPurged." is shared with no other kind; no user of the helper is made looser |

**Part 7.** The fix removes the race from that test; it does not hide it. The recorder keeps the last place under the words alone ("func placed(_ text: String, at frame: CGRect) { frames[text] = frame }", `Malinois/Views/OnScreenText.swift:109`). The countdown and calibration are separate branches, each with its own copy of the screen-recording line (`Malinois/Views/ArmingView.swift:73`, `:76`, `:735`). Laid out once calibration has begun (`Item276ScreensFixesBuildTests.swift:707`), the screens never hold a second copy: the change to the card keeps the same `ArmingWarnings`, and only the Guided Access line is made anew, under a key of its own place. The three mutations that name this test act on every phase, so the move loses none of them.

**Why it flaked.** The two figures (20.5 and -36) fit the countdown's copy after the Guided Access line was added to it on its way out. The old order ended Guided Access in the same turn of the main actor in which the poll saw calibration, so one update could hold both changes. That is the helper's reading of the figures, not a run.

**`testTheLineIsWholeAndFollowsInEveryPhase`.** I agree with the round's reading that the stale record can reach it (mythos-b96-13), with two qualifications. In ordinary timing the trigger is absent: Guided Access is off before and after the change of phase there, so calibration's copy reports last. And a stale place can fail the test as well as pass it: the countdown's ordinary place lies under REC and passes; the place of a copy that changed as it went lies above REC and fails, as part 7's did. The plain false pass needs no race: a calibration screen with no screen-recording line at all still finds the countdown's remembered place at its unwrap. A correct test would read that line's place only on screens first drawn in the phase, as part 7 now does, or give the line a report that carries its place, as the Guided Access line has.

**Other tests of the kind.** The two card tests of mythos-b96-13. Every other reader of `frames` in `MalinoisTests` takes a fresh picture of one phase or reads a view that exists once. `Item276ScreensWordsTests` reads `shown` alone, which forgets.

### 4. The tools change

- **The count is right at this commit:** 4,104 lines hold `func test`, less the probe's 1 and the macOS-only classes' 85, is 4,018, the suite's count.
- **The published number is protected by the sum,** not by the list: the step stops unless the tree's count equals `--tests` plus the macOS-only classes'. A probe class renamed or given an ordinary test makes the sum fail; one removed takes nothing off, rightly.
- **One way in:** outside `test/` the only `git commit` is `tools/release/lib/common.zsh:563`. The tag is lightweight, and the push refuses any other kind (`tools/release/push-public.zsh:43`).
- **The read-back's lines are those of the object pushed:** the push requires the staged main to be the hash the stage printed, and nothing commits in between.
- **Each new case fails without its guard,** by reading, with the gaps of mythos-b96-14.

### 5. The documents

Every changed sentence was checked against the code. The exceptions are mythos-b96-15 to -21. Build 96 in all eight shipped configurations; no document says "1.16 (95)" where it should say 96. The description is 3,995 characters (lines 222 to 265 of `store/APP_STORE_LISTING.md`). neon-1's change makes no sentence of README.md or SECURITY.md untrue.

## What I could not review, and why

- **Any run.** Every "fails" and "passes" is by reading; the owner's counts under each undo agree with the tests named.
- **SwiftUI's own behaviour:** the order of geometry reports and how long a removed view lives. Part 7's account and mythos-b96-13 rest on the round's figures and the code.
- **iOS's and Apple's side:** that Control Center, Notification Center and Siri leave the app inactive and not in the background; that Siri leaves the Sound tripwire's microphone alone; that iOS does not wake an app closed from the app switcher; what iOS does with a notification request under Guided Access; the real rate of Motion trips in the hand.
- **The owner's git configuration** (mythos-b96-7 depends on it): not opened, by the rules.
- **What is not in the folder:** the red and fix commits, the ledger, the throwaway screenshot test, the earlier capture of screenshot 5, the other eight headline images' history.
- **The 6.5-inch screenshots** I did not view myself; a helper did.

## Appendix: the tests and mutations

None was run or compiled. A2 and the mutations M1, M2 and M6 are mine; the rest were written by helpers, and I checked that the seams and anchor texts they name exist. The helpers' notes hold three more: a guard test for mythos-b96-18 (`E-flood-lost-network.md`), a whole-caption test for mythos-b96-10 (`A-words.md`) and a probe that makes part 7's race on purpose (`B2-layout-tests.md`).

### A1 (mythos-b96-1), for `Item152FloodAlarmTests`; expected to pass

```swift
/// With Camera off no capture stands between two trips: eleven readings above the bar, a twentieth of a second apart,
/// are eleven trips handled on their own, and the eleventh is the flood's onset.
func testWithCameraOffAPhoneInMotionReachesTheFloodBarInAboutASecond() async throws {
    let settings = AppSettings()
    settings.gracePeriodSeconds = 0
    settings.requireGuidedAccess = false
    settings.jammingResponse = true
    settings.responseMode = .stealth
    settings.enabledSensors.remove(.camera)
    let store = EventStore()
    let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store,
                                                      cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                      entitlements: ProEntitlements(resolvedAs: .trial),
                                                      timing: EngineCharacterizationTests.fastTiming))
    engine.beginArming()
    engine.confirmGuidedAccessAndStartGrace()
    let armed = await waitFor({ engine.state == .armed }, timeout: 5)
    XCTAssertTrue(armed, "armed")
    let motion = try XCTUnwrap(engine.monitors[.motion] as? MotionMonitor)
    motion.startWatchingForTesting(at: Date(), restingGravity: (0, 0, -1))
    let began = Date()
    for reading in 0...MonitoringEngine.floodTripThreshold {            // eleven readings
        let before = store.events.count
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.3, at: Date())   // a jolt above the bar
        let handled = await waitFor({ engine.state == .armed && store.events.count == before + 1 }, timeout: 1)
        XCTAssertTrue(handled, "reading \(reading + 1) was a trip with a record of its own, and Motion re-armed")
        if reading < MonitoringEngine.floodTripThreshold { try? await Task.sleep(nanoseconds: 50_000_000) }
    }
    XCTAssertNotNil(engine.liveFloodAnchorID, "the eleventh trip is the flood's onset")
    XCTAssertLessThan(Date().timeIntervalSince(began), 2, "in about a second")
    engine.disarm()
}
```

### A2 (mythos-b96-2), for `Item276FileCopiesTests`; by reading, its last assertion fails at `88775f0`

```swift
/// A download's file is stored and its room measured before the record names it. iCloud's answer, none of its files,
/// handled in that gap, marks the capture lost; the download then joins the photo to the record under the mark.
func testAnAnswerHandledWhileADownloadIsLandingDoesNotMarkThePhotoLost() async throws {
    let rig = screenRig()
    let event = try photoEvent(rig.store, at: Date(), bytes: 20)
    rig.store.mediaBudgetForTesting = 8
    rig.store.discardNeedsCheck = { _ in true }
    rig.store.add(event)
    await settle(rig.store)
    XCTAssertEqual(logged(rig.store, event)?.mediaDiscardUnchecked, true, "removed with its check owed")
    rig.store.mediaBudgetForTesting = 20_000
    let photo = FileManager.default.temporaryDirectory.appendingPathComponent("Item276-\(UUID().uuidString).jpg")
    try Self.picture().write(to: photo)
    addTeardownBlock { try? FileManager.default.removeItem(at: photo) }
    rig.engine.fullMediaFetchForTesting = { _, _ in
        CloudExfiltrator.FullMediaFetch(media: [CloudExfiltrator.FetchedMedia(slot: "front", camera: "front",
                                                                               fileURL: photo)], complete: true)
    }
    rig.store.downloadMeasuredForTesting = {   // the file is stored; the record does not name it yet
        rig.store.downloadMeasuredForTesting = nil
        rig.store.resolveDiscardCheck(event.id, landed: [], epoch: rig.store.events.first { $0.id == event.id }?.receiptEpoch)
    }
    let result = await rig.engine.downloadFullEvidence(for: event.id)
    XCTAssertTrue(result.landed, "the download landed")
    let after = try XCTUnwrap(logged(rig.store, event))
    XCTAssertTrue(onDisk(rig.store, after.mediaFilename), "the photo is on the phone")
    XCTAssertNotEqual(after.mediaDiscarded, true, "a photo on the phone is not marked lost")
}
```

### A3 (mythos-b96-3), for a store test class; by reading, its last assertion fails at `88775f0`

```swift
@MainActor
func testALookMadeWhileTheDeletionIsQueuedDoesNotEndTheCheckUnmarked() async throws {
    let switches = EventStore.SwitchesForTesting()
    let store = EventStore(switchesForTesting: switches)
    addTeardownBlock { @MainActor in switches.writeDelay = 0; store.drainIOForTesting() }
    store.discardNeedsCheck = { _ in true }
    let name = UUID().uuidString + ".jpg"
    try FileManager.default.createDirectory(at: store.mediaDirectory, withIntermediateDirectories: true)
    try Data(count: 20).write(to: store.mediaDirectory.appendingPathComponent(name))
    let capture = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], mediaFilename: name,
                        primaryCamera: "front", cloudSyncState: .pending)
    store.add(capture)
    store.drainIOForTesting()
    switches.writeDelay = 1.5                 // the file queue is slow from here: the deletion waits behind the log
    store.mediaBudgetForTesting = 8
    store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))   // asks the size limit
    let deadline = ContinuousClock.now.advanced(by: .seconds(1))
    while store.events.first(where: { $0.id == capture.id })?.mediaFilename != nil, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    let file = store.mediaDirectory.appendingPathComponent(name).path
    XCTAssertEqual(store.events.first { $0.id == capture.id }?.mediaDiscardUnchecked, true, "removed, its check owed")
    XCTAssertTrue(FileManager.default.fileExists(atPath: file), "its deletion is still queued")
    store.mediaBudgetForTesting = 20_000      // the name written back fits, so no second removal repairs it
    var stale = capture
    stale.endDate = capture.endDate.addingTimeInterval(1)
    store.update(stale)                       // a copy from before the removal names the file again
    store.resolveDiscardCheck(capture.id, landed: [], epoch: nil)   // iCloud holds none
    switches.writeDelay = 0
    store.drainIOForTesting()                 // the queued deletion runs
    let after = try XCTUnwrap(store.events.first { $0.id == capture.id })
    XCTAssertFalse(FileManager.default.fileExists(atPath: file), "the photo is gone")
    XCTAssertTrue(after.mediaDiscarded == true || after.mediaDiscardUnchecked == true,
                  "a capture that is gone is marked lost, or its check is still owed")
}
```

### A4 (mythos-b96-5), for `Item276ScreensFixesBuildTests`; if it passes at all three sizes the finding is refuted for that set of notices

```swift
func testAMicrophoneThatNeverStartedIsInViewOnTheCard() async throws {
    let armedOnce = OnboardingState.hasArmedOnce
    OnboardingState.hasArmedOnce = true
    defer { OnboardingState.hasArmedOnce = armedOnce }
    var timing = EngineCharacterizationTests.fastTiming
    timing.calibrationDuration = 0.5
    timing.calibrationReview = 60
    let rig = makeRig(timing: timing)
    rig.settings.gracePeriodSeconds = 1
    rig.settings.enabledSensors.insert(.audio)              // the Sound tripwire on
    rig.settings.cloudBackup = false                        // a first notice
    rig.settings.cameraReadiness = .instant
    rig.camera.warmUpError = NSError(domain: "AVFoundationErrorDomain", code: -11_800,
                                     userInfo: [NSLocalizedDescriptionKey: "The operation could not be completed"])   // a second
    rig.camera.microphonePermission = .granted              // so the arm writes no "denied" notice
    rig.engine.simulateGuidedAccessForTesting(on: false)
    rig.engine.beginArming()
    rig.engine.confirmGuidedAccessAndStartGrace()
    defer { rig.engine.disarm() }
    let screens = try [DynamicTypeSize.large, .xxxLarge, .accessibility5].map {
        ($0, try layOut(arming(rig).environment(\.dynamicTypeSize, $0), size: Self.small))
    }
    defer { screens.forEach { $0.1.close() } }
    let card = await settles(within: 10) { rig.engine.showingCalibrationReview }
    XCTAssertTrue(card, "the card")
    XCTAssertEqual(rig.engine.lastCalibration?.audioQuality, "Microphone unavailable")
    XCTAssertNil(rig.engine.audioNotice, "no notice of its own")
    try await Task.sleep(for: .milliseconds(500))
    for (size, screen) in screens {
        screen.host.view.layoutIfNeeded()
        let view = Self.scrollViews(in: screen.window).first.map { $0.convert($0.bounds, to: screen.window) }
            ?? CGRect(origin: .zero, size: Self.small)
        let frame = try XCTUnwrap(screen.recorder.frames["Microphone unavailable"], "its row at \(size)")
        XCTAssertLessThanOrEqual(frame.maxY, view.maxY + 0.5, "the only sign of it, in view at \(size): \(frame) in \(view)")
    }
}
```

### A5 (mythos-b96-7), for `run-all.zsh`'s public-commit block; expected: the second check fails at `88775f0`

```zsh
print -l '#!/bin/sh' 'cat > /dev/null' 'echo "[GNUPG:] BEGIN_SIGNING" >&2' \
  'echo "[GNUPG:] SIG_CREATED D 1 8 00 0 STANDIN" >&2' \
  'printf "%s\n" "-----BEGIN PGP SIGNATURE-----" "" "stand-in" "-----END PGP SIGNATURE-----"' > $SCR/standin-gpg
chmod +x $SCR/standin-gpg
print -l "[commit]" "	gpgsign = true" "[gpg]" "	program = $SCR/standin-gpg" "[user]" "	signingkey = SOMEONE-ELSE" \
  > $SCR/signing.gitconfig
PCD=$(pc_repo signing)
expect "public commit: a signing setting in git's config, it still commits" 0 "" \
  env GIT_CONFIG_GLOBAL=$SCR/signing.gitconfig zsh -c "source $TOOLS/lib/common.zsh && cd ${(q)PCD} && public_commit 'a page'"
[[ -z $(git -C $PCD cat-file commit HEAD | sed -n '/^$/q; /^gpgsig/p') ]] && ok "public commit: it carries no signature" \
  || bad "public commit: it carries a signature block"
```

### A6 (mythos-b96-22), for `Item152FloodAlarmTests`; a sketch, expected to pass today, which is the hole

Build the engine as A1 does (Alert in place of Stealth, Camera off, `engine.simulateConnectivityForTesting(online: true)` before arming, and `timing.blackoutDebounce = 60` to keep the timed check out), then:

```swift
engine.simulateConnectivityForTesting(online: false)
let lost = Date()
for _ in 0...MonitoringEngine.floodTripThreshold {      // ten trips of their own, and the onset
    engine.handleTrip(.motion)
    let settled = await waitFor({ engine.state == .armed }, timeout: 1)
    XCTAssertTrue(settled)
}
XCTAssertLessThan(Date().timeIntervalSince(lost), MonitoringEngine.offlineBlipFilter, "all inside the 2 seconds")
XCTAssertNotNil(engine.liveFloodAnchorID, "the flood has begun, after the loss")
await keepTripping(engine, for: 3)                       // carried on, well past the 2 seconds
XCTAssertNotEqual(engine.escalation, .blackout, "no trip took the decision")
XCTAssertEqual(store.events.filter { $0.triggeredSensors.isEmpty && !$0.isStateChange }.count, 0, "no Signal loss entry")
engine.disarm()
```

### The mutations

Each "find" text occurs once in its file. "Should fail" names the tests that ought to; by reading, none does.

| | File | Find | Replace with | Should fail |
|---|---|---|---|---|
| M1 | `Malinois/Services/EventStore.swift` | `                break    // a photo or clip of it is here again (neon-1): nothing lost, and nothing landed is noted` | `                events[idx].uploadedMedia = events[idx].mediaManifest` | `Item276FileCopiesTests/testACaptureADownloadBroughtBackIsNotMarkedLostWhenICloudNoLongerHasIt` |
| M2 | `Malinois/Services/EventStore.swift` | `            case .nothing, .notAPlainFile: continue` | `            case .notAPlainFile: return true` and, on the next line, `            case .nothing: continue` | a new guard: a folder put under the camera name before the check, then marked lost |
| M3 | `Malinois/Views/SettingsView.swift` | `turning it on restores them. Another device with alerts on may restore them, ` | `turning it on restores them. Another iPhone or iPad gets these alerts once Malinois is installed on it, opened once and allowed to send notifications. Another device with alerts on may restore them, ` | `Item276ScreensWordsTests/testTheFourPlacesSayWhatTheOtherDeviceNeeds`, `testSettingsShowsTheCaptionWithTheOtherDevicesSentence` |
| M4 | `Malinois/Views/ArmingView.swift` | `                if checking {   // the last line, grey, while the checks are out (mythos-16)` | the same line with `true` for `checking` | a test that reads the countdown for the line's absence |
| M5 | `Malinois/Views/EventLogView.swift` | `        restoreOwed && pro && verified && !readToTheEnd` | `        restoreOwed && verified && !readToTheEnd` | `Item276CutBackTests/testTheEmptyEventLogOnFreeSaysTodaysWords` |
| M6 | `Malinois/Views/ArmingView.swift` | `            if captured {` | `            if captured, place == Self.countdownPlace {` | `testCalibrationAndTheCardShowTheLineFirstAndWholeAtTheLargestText` (it should, at its unwrap of the line's place) and `testTheLineIsWholeAndFollowsInEveryPhase` |

M6 is the one that tells mythos-b96-13's two ways apart: run `testTheLineIsWholeAndFollowsInEveryPhase` under it twenty times. Every run must fail in calibration; a pass means the countdown's stale place was read.

The helpers' full notes, with every quote, are in `_REVIEW_NOTES_mythos5.2/`.
