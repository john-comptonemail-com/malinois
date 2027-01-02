What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# Review of Malinois 1.14 (92) at `86242ca` — GLM-5.3 (Z.ai), open review

Date: 2026-11-17. This is the open review (no checklist); I chose my own targets. Everything below
is from reading the code in this folder and from the test runs listed here; I changed nothing in the
folder but this report, and built only in my own scratch space.

## Tests I ran (own simulator `Malinois-Review-glm53`, iOS 27.0, iPhone 17 Pro; deleted afterwards)

Named tests from the suite, to check the 1.14 claims I report on:

```
Executed 3 tests, with 0 failures — Item247RoundATests: testADisarmInsideAFloodsQuietWindowSendsItsFinalCount,
  testAnEntryThePadCouldNotCheckIsNotShownAsAWrongPIN, testAnInterruptionsEndClearsItsOwnWarning
Executed 5 tests, with 0 failures — Item247RoundC2Tests: testACopyOfALogRecordThatArrivesWhileWaitingDoesNotReplaceItAtTheUnlock,
  testAFileSealedJustAfterTheReloadReadsTheLogDropsWhatWasReadAndNotWhatWasRecorded;
  Item250RoundD4Tests: testALaunchWhileLockedMakesItsCopiesCheckOnceTheLogIsRead,
  testAPlainRequestWhileASweepRunsIsOwedASweepAfterIt, testARequestWhileASweepRunsAddsNoSweepWhenNothingIsLeftWaiting
```

Two probe tests I wrote myself (in my scratch copy only, not in this folder), for a corner the suite
did not pin — a record arriving from iCloud **while the log cannot be read** (a locked launch's pull
running before the unlock):

```
Executed 2 tests, with 0 failures — GLM53ProbeTests (my own):
  testAMirrorThatArrivesWhileTheReadingWaitsSurvivesTheUnlock — another device's record pulled while
    the phone is locked survives the unlock's reload, reaches the disk log, and does not disturb the
    phone's own first-hand record.
  testARecordMadeWhileWaitingAndAMirrorThatArrivedBothSurvive — an interruption record made while
    locked, plus a mirror pulled meanwhile, both reach the disk log at the unlock, each in its own
    character (first-hand stays first-hand; the mirror does not adopt it).
```

I did not re-run the full suite (it passed on these files; a repeat answers nothing).

---

## 1. For the owner, in plain English

**Overall judgement.** This is the most carefully hardened personal app codebase I have reviewed.
I went looking, as asked, for a way past the PIN, for evidence being lost, forged or mis-delivered,
and for silent failures — concentrating on the parts 1.14 changed and on corners that looked less
travelled (the watch relay, the notification extensions, the Mac verifier, the release tools, the
documents). I found **no critical or high-severity defect in the code as it stands**. Every attack
path I worked through ends at a gate that holds: the disarm is PIN-gated on every route in;
wrong-PIN entries are evidence; the lockout cannot be rewound by the clock, a restart or a refusing
Keychain; the log is never written over while it cannot be read; first-hand evidence always outranks
anything arriving over the network; the evidence bundle resists the forgeries I know how to attempt;
Share leaks no account or device identity; nothing leaves the device except to the verified iCloud
account. The items below are residuals and priorities, not holes someone can walk through today.

**The problems that matter, most serious first:**

1. **The defeat you already know about is still completely silent on your other devices — and the
   fix you planned for 1.14 is not in this build.** Someone who knows your iPhone passcode (and can
   leave Guided Access, which the passcode lets them do after a forced restart) can delete Malinois
   and reinstall it. The reinstall's "Forgot PIN?" accepts that same passcode and lets them set a
   new PIN, and "Verify iCloud" then pulls your whole synced evidence log down to their hands. What
   happened *before* the wipe was already uploaded — that part of the design works — but the wipe
   itself, the PIN reset and the iCloud verification raise no alert anywhere. Your README says this
   honestly; your store listing's first line ("even someone who knows your iPhone passcode") sells
   the protection without that qualifier. The two alerts you have already scoped for 1.14 (Forgot
   PIN completed; a new installation verified iCloud) are exactly the right medicine. **Fix in
   1.14 — I would hold TestFlight for them.**

2. **A capture that never ends still silences the rest of an armed session — the backstop you
   planned is also not here yet.** If the camera accepts a clip and then never reports the clip's
   end, the response that awaits it stays "in flight": further trips are folded into a record that
   never finishes, no new event is created, and nothing but a disarm (or the app being killed)
   clears it. You found this yourself and scoped a backstop for 1.14. My reading agrees with your
   diagnosis: stills are bounded by the pipeline's own clock, but a clip's end-wait is not bounded
   by anything the app controls. **Fix in 1.14, as planned.**

3. **Someone holding your iCloud account can erase chosen cloud copies and nothing anywhere says
   so.** The launch check notices only when *most* of the newest 20 synced records are gone, and a
   single missing record is deliberately never treated as deletion. So a person with your iCloud
   credentials can delete one incriminating record — or up to ten of the newest twenty, and any
   number of older ones — from the cloud, and the phone will keep showing "iCloud synced" on those
   rows and raise nothing. Your SECURITY.md says "when most are gone", which is accurate but does
   not tell the owner that surgical deletion is invisible. The phone's local copy survives (this is
   a cloud-copy loss, not phone loss). **Not a 1.14 blocker; worth a small report-only notice (see
   glm53-2) or at least plainer words in SECURITY.md.**

4. **The flood's final count can reach iCloud before it reaches the phone's own disk.** At a disarm
   with a flood still open, the app pushes the final count to iCloud and queues the local disk write
   behind whatever the disk queue is doing (a clip being saved can hold it for seconds). If the app
   is killed inside that window, iCloud keeps the higher count and the phone keeps the older one —
   and because a phone always prefers its own copy of its own record, the two never reconcile. Harm-
   less to the evidence itself, but it is a real "the cloud copy and the phone disagree forever"
   case on exactly the record type (sustained tampering) where you'd want them to agree. **Later.**

5. **Documents: two small claim-accuracy items** (details in section 3): the listing's headline
   oversells against your own Tier-2 documentation, and SECURITY.md's "when most are gone" hides
   the surgical-deletion case. Neither is false as written; both are quieter than the truth.

**What must be fixed in 1.14 before TestFlight:** in my judgement, only the two planned items you
have already scoped — the camera-end backstop (finding 2) and the two cross-device alerts (finding
1). Everything I found myself can wait for a later release.

---

## 2. Findings, most severe first

### glm53-1 — Tier-2 defeat remains unsignalled; the planned 1.14 alerts are absent
- **Severity: Medium. VERIFIED** (code reading; the gap is also stated in this folder's status note).
- **What is wrong:** Nothing new is broken. The residual is that the two owner alerts scoped for
  1.14 — one when "Forgot PIN?" completes, one when a new installation verifies iCloud — are not in
  this build, so the documented Tier-2 path (forced restart ends Guided Access; passcode-holder
  reinstalls; `recoveryKind` routes to `.lostSetupFlag`; "Forgot PIN?" accepts device-owner auth at
  `PINViews.swift:329-346`; a new install verifies iCloud and pulls the synced log) completes with
  no signal on the owner's other devices. The reinstall record that does get written
  (`MonitoringEngine+Reinstall.swift:64-76`, "reinstalled") is a *silent* audit row — pushed as a
  state record, no alert, and only written at the first arm or first verify, by which time the
  person choosing the new PIN is the one holding the phone.
- **Concrete situation:** the owner's colleague knows the iPhone passcode from watching it typed.
  The owner arms Malinois and leaves. The colleague force-restarts the phone (documented: ends the
  session), unlocks with the passcode, deletes Malinois, reinstalls it from the App Store, taps
  "Forgot PIN?", authenticates with the device passcode, sets a new PIN, taps Verify iCloud. Every
  event recorded before the restart was uploaded and alerts did go out then — but the wipe, the new
  PIN and the iCloud read-through raise nothing. The owner's other devices show nothing new after
  the restart moment (the heartbeat trail's silence is the only trace, and only if the owner goes
  looking).
- **Evidence:** `KeychainService.recoveryKind` (`KeychainService.swift:189-195`) routes a surviving
  PIN with a lost setup flag to `.lostSetupFlag`; `PINContinuityView` offers "Forgot PIN?" gated
  only by `LAContext` device-owner auth; `noteRecoveryFinished` writes no record for this path
  (only the reinstall case, `MonitoringEngine+Reinstall.swift:23-25`); the folder's own status
  paragraph lists both alerts as "planned … not in this folder yet".
- **Smallest fix:** land the two planned alerts (they are already scoped; this is an endorsement of
  priority, not a new design). A belt-and-braces addition: write a status row the moment a
  "Forgot PIN?" reset completes on an install with existing evidence, not only on the reinstall path.
- **Probe that shows it:** on a device (or UI test), complete "Forgot PIN?" on an install whose log
  holds records; observe no new status row and no push, and that other devices hear nothing.
- **Fix in:** 1.14 (as the owner already planned).

### glm53-2 — Surgical cloud-copy deletion is invisible below the "most" threshold, and the "iCloud synced" badge then overstates
- **Severity: Medium. VERIFIED** (code reading).
- **What is wrong:** the launch check `checkCloudCopies` samples the newest 20 *synced, bound*
  records and treats loss as deletion only when `missing >= 2 && missing * 2 > sampled`
  (`MonitoringCloudCoordinator+CloudCopies.swift:27-37`). So one targeted record — or up to 10 of
  the newest 20 — can be deleted from iCloud by someone holding the account with no notice
  anywhere, and records older than the newest 20 are never checked at all (they cannot be told
  apart from the app's own cloud retention, which is why the check is scoped this way). Meanwhile
  the phone's rows keep the "iCloud synced" badge, which reads as true-now.
- **Concrete situation:** someone has the owner's iCloud credentials (a partner, a family account
  member after a share). They sign in on any device, open Malinois's private database records in
  the CloudKit dashboard or via another installed copy, and delete the one record that names them.
  The owner's phone never says anything; if the phone is later lost or wiped, that record is gone
  from every copy that existed.
- **Evidence:** `cloudCheckSample` (newest 20), `cloudCopiesDeleted` (`missing >= 2 && missing * 2 >
  sampled`), and the badge logic in `CloudSyncState.badge` — a `.synced` row keeps its badge with
  no re-check. SECURITY.md line ~664 documents the mechanism accurately ("when most are gone") but
  not the sub-threshold case.
- **Smallest fix:** report-only, not requeue: when *any* sampled bound record is missing at the
  launch check, put a one-line notice on Home ("iCloud is missing N of this phone's newest
  records") without acting on it, so the owner can look; and/or name the numbers in SECURITY.md.
  (Requeueing below the threshold would fight the app's own cloud retention — do not do that.)
- **Probe that shows it:** unit level — `cloudCopiesDeleted(sampled: 20, missing: 10)` is `false`
  today; the existing tests pin this deliberately, so the fix is a wording/reporting change, not a
  rule change, and its tests should be updated with intent.
- **Fix in:** later (or words-only in 1.14).

### glm53-3 — A clip whose end never arrives stalls the trip responder for the rest of the session
- **Severity: Medium (owner already knows; not in this build). VERIFIED** (code reading).
- **What is wrong:** the owner's own planned 1.14 camera round includes "a backstop for a capture
  that never reports its end". Reading the pipeline confirms the exposure is real and specifically
  clip-shaped: stills are bounded by the whole-attempt clock (`EvidenceCapturePipeline.swift` —
  `captureStill` "the whole-attempt clock bounds this await independently of the camera queue"),
  but a started clip's `endClip` await has no such bound. While the response hangs,
  `isHandlingTrigger` stays true and `handleTrip` folds every later trip into the in-flight record
  (`MonitoringTripResponder+Responses.swift:37-41`), so no new event, no new capture, and a fresh
  alert is only ever an extension of the old window.
- **Concrete situation:** a long "until clear" or fixed clip is ending when the camera stack wedges
  (an interruption that never posts its end). The thief now has the rest of the armed session with
  the sensors effectively recording into a drawer that is never emptied; the owner's other devices
  see only the first alert.
- **Evidence:** `respond`'s await chain (`capturePipeline.capture` → `camera.endClip()`), and the
  owner's status note placing the backstop in 1.14's remaining work.
- **Smallest fix:** as planned — a deadline on the clip-end await that treats expiry as a capture
  failure (reason already exists: `CaptureFailureReason`), releasing the cadence/trigger claim.
- **Probe:** a fake camera whose `endClip` never resolves, then a second trip; assert a second
  event exists within the deadline.
- **Fix in:** 1.14 (as the owner already planned).

### glm53-4 — The flood's final count can be newer in iCloud than on the phone, permanently
- **Severity: Low. VERIFIED** (code reading).
- **What is wrong:** `sealFloodAtDisarm` (`MonitoringTripResponder+Responses.swift:482-487`) calls
  `eventStore.flush()` and immediately pushes the final count to iCloud. `flush()` is
  `persist()` — an *asynchronous* queue (`EventStore.swift:3070-3090`); a clip being stored ahead of
  it can hold the queue for seconds (the codebase's own `cancelWriteWait` comment says so). If the
  process dies inside that window after a disarm, iCloud holds the final count and the local log
  the older one; the merge rule "first-hand evidence always wins" then keeps the phone's older copy
  forever, and a later pull will not overwrite it.
- **Concrete situation:** a flood of tapping ends only when the owner disarms; the count is 63.
  iCloud learns "63"; the phone is killed before its queued write lands and retains "62". Later,
  the owner Shares the event: the ZIP shows the phone's own 62 with valid signatures — nothing is
  forgeable — but a recipient who also saw the cloud copy sees different numbers with no
  explanation.
- **Smallest fix:** in `sealFloodAtDisarm`, wait for the queued write as cancellations already do
  (`eventStore.waitForQueuedWrites(atMost: 2)`) before pushing the fact, or push after the write's
  `onDurableWrite`.
- **Probe:** with `writeDelayForTesting` set past the push, disarm inside a flood and kill the
  store (drop the queue); compare disk vs the pushed fact.
- **Fix in:** later.

### glm53-5 — Documents: two claims quieter than the truth
- **Severity: Low. VERIFIED** (documents vs code/behaviour).
  - The App Store listing's first line — "Malinois detects when someone handles your unattended
    iPhone, **even someone who knows your iPhone passcode**" — is true of *detection before the
    defeat* and qualified deeper in the same listing ("a forced restart, which ends monitoring, is
    recorded…"), but the headline sentence a buyer reads first carries no hint that the passcode
    holder can end the whole story with a reinstall. Suggested wording: append "…and it keeps
    recording until the phone is restarted or the app is removed — a passcode holder can still end
    protection that way; what happened up to then has already been uploaded."
  - SECURITY.md's deletion-detection paragraph says the launch check acts "when most are gone". A
    reader cannot tell that one missing record — or ten of the newest twenty, or any number of
    older ones — raises nothing (glm53-2). Suggested wording: "…when most of the newest records
    are gone (more than half of the newest twenty). A single missing record, or older ones, cannot
    be told apart from the app's own cloud cleanup, so nothing is said about them."
- **Fix in:** with the store text update that 1.14 will need anyway.

---

## 3. Wrong claims in the documents

I read the README, SECURITY.md, `_PUBLIC_README.md`, `_LIVE_APP_STORE.md`, `store/` (listing,
review notes, privacy policy, support page) as a user would. I found **no false claim**. The two
items above (glm53-5) are accuracy-of-emphasis, with suggested wording given there. Spot-checks
that held up: the retention numbers (500 incidents / 100 + 100 status entries / ~2 GB media)
match `EventStore`'s constants; "upload starts before capture" matches `respond`'s step 1a; the
camera/microphone permission timing claims match `Info.plist` usage text and the request points;
the verifier's PASS wording matches what `EvidenceBundle.check` actually verifies, including its
honest "cannot show" list; the privacy manifest declares no collection and the code sends nothing
anywhere but the owner's CloudKit container.

---

## 4. Where I went

**Attacked and found sound (code reading unless noted):**
- **Every disarm route** — `ArmedView`'s pad, `RecoveryCancelPINView`, `cancelArming` — all gated by
  `KeychainService.verifyEntry`; `disarm()` itself is unreachable without a verified PIN;
  `sessionPhase`'s card phase correctly closes the no-PIN cancel window (ADR 0089).
- **The PIN machinery** — PBKDF2 with a Keychain salt, no salt minting on verify, sealed-vs-missing
  keychain reads, uptime-based lockout that a clock change or restart cannot rewind, the in-process
  mirror for a refusing Keychain, `.notChecked` entries neither shown as wrong nor recorded
  (pinned by a test I ran).
- **The 1.14 locked-launch reading state machine** — `LogReading`'s five states, the wait's two
  signals, `madeWhileWaiting` copy-taking, the drop-what-was-read rule when a companion file seals
  mid-read, and the launch pull running before the unlock (my two probe tests, above).
- **The upload sweep** — single-flight with owed rerun, nothing runs for nothing, door-closing on
  throttles, late-disarm alert stand-in (three tests I ran from round d4).
- **Trip/flood/jamming** — fold-during-capture, per-sensor and aggregate flood coalescing with the
  cadence still, blackout canary with the stationary and blip filters, the disarm's flood seal
  (test run), interruption-notice scoping (test run), the siren's interruption resume at full
  volume and its 5-second recheck.
- **Evidence integrity end to end** — `EvidenceSigner`/`EvidenceSignatureFile`/`EvidenceKeyService`
  wiring, the bundle writer/reader, the export statement's show-list, `unnamed`/`ambiguous`/
  `chainBreak`, the ZIP layout parser in the Mac verifier (I tried to construct a ZIP that reads
  differently to different readers and the `ZIPLayout`/three-readings combination closes the ones I
  know), Share's refusal to bundle when facts or bytes drift from the last signed revision, and the
  absence of account/device identifiers in signed facts.
- **Cloud safety** — `CloudEnrollment`'s installation-bound account, empty-binding holds, the
  owed-bindings deferral (with its known in-memory-only limit), `authorizeUpload`'s binding check,
  the different-account decline on requeue, heartbeat gating.
- **Periphery** — the watch app and both notification extensions (burst quieting, relay inbox
  dedupe, owed-alert lists, wake holding), `WatchAlertRelay`'s hold-until-resolved behaviour,
  `PrivacyCover`, `RootView`'s recovery/welcome routing, the welcome screen's PIN-less Test Sensors
  (records nothing; only offered when no PIN exists), StoreKit early-access gating, the release
  tools' stop-at-surprise rules, and the test-isolation machinery itself.

**Could not check, and why:** live CloudKit and App Attest behaviour (no account/network in the
simulator; the verifier's Apple-root path and the phone's attestation flow are only exercised by
the suite's fakes); real-device camera/audio edge behaviour (interruptions, route changes, the
speaker-pinned siren) — the simulator cannot produce them; WatchConnectivity on real hardware;
App Review outcomes; and the Watch UI's rendering. The full 2,601-test suite was not re-run per
the ground rules; everything I ran is listed at the top.

**Blind spot I would flag about the process, not the code:** the suite and the code comments show
many rounds of excellent adversarial review, but they concentrate on the engine, the store and the
evidence chain — the same places every round. The least-tested surface by far is the *periphery
that must merely stay boring* (watch extensions, StoreKit, the release tools' failure corners). I
looked there this round and found nothing; future rounds would get more per hour from device-leg
probes of the camera/audio paths (where the two known 1.14 items already live) than from another
pass over `EventStore`.
