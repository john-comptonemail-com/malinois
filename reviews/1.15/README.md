# 1.15: the full review

Malinois 1.15 had one full review, of the build archived, submitted to the App Store and released as 1.15 (94). Its
commit, `3e9fa51`, is in the private repository, not in this one. Before it, each of 1.15's six features had shorter
reviews of its design and of its code, and the TestFlight build one more: by the reviewer that runs in Codex
(gpt6.2-astra), the code ones also by Gemini 4 Neon. Those shorter reviews are not published here.

**How to read the table of findings.** It has one row per finding; a finding that several reports raised has one row
that names them all. The severity is the reviewer's own. "What was done" uses a few fixed words:

- **Fixed in 1.15's documents:** a sentence was corrected before 1.15's publication, in SECURITY.md, the public README,
  the support page, the privacy policy, the App Review notes or the App Store's What's New; "and its release tools", that
  the tools that check and publish the release were fixed too. No finding needed a new build: 1.15 (94) shipped as
  reviewed.
- **Planned for a later release:** the work is recorded for 1.16 or later.
- **As designed:** the behaviour is intended, and SECURITY.md, the README or a decision record (`docs/adr`) says so;
  the row says where.
- **Stated as a limit:** not changed, and SECURITY.md or the README says so.
- **Not changed:** with the reason.
- **Not confirmed:** what the check found instead.
- **Already known:** found before, by an earlier review or the project's own work; the row says where.
- **Fixed in 1.16:** added with 1.16's publication, to the one row whose finding was left out of its report until its
  fix shipped; the row says how, and names its tests.

Where a finding was left out of its report until its fix shipped, its row says so; one of 1.15's was, in Gemini 4
Neon's report, until 1.16. The reports name files and lines of `3e9fa51`; some files they name (the store texts, the release tools, the
private repository's README and the prompts) are not in this repository. Details of the Mac the review ran on are taken
out: the review folder's name. GPT-6.2 Astra is the reviewer named gpt6.2-astra elsewhere in this record.

## The review

| Review | Date | Candidate | Report | Prompt | Its verdict, in its own words |
|---|---|---|---|---|---|
| 1 | 2026-12-11 | `3e9fa51` | [gpt6.2-astra](1-3e9fa51/gpt6.2-astra.md) | open | "Hold build 94. I would submit a new build after fixing two evidence problems." |
| | | | [Gemini 4 Neon](1-3e9fa51/Gemini-4-Neon.md) | structured | "Yes — submit 1.15 (94) as it is, with no new binary build." |
| | | | [Mythos 5.2](1-3e9fa51/Mythos-5.2.md) | a brief written for it | "Would I let 1.15 (94) go to the App Store as it is? Yes."; "Nothing I found needs a new build." |

The review folder had three prompts: **structured**, with a checklist, given to Gemini 4 Neon; **open**, which sets out
the threat model and leaves where to look to the reviewer, given to gpt6.2-astra; and **a brief written for one
reviewer**, Mythos 5.2. Its brief re-ran the table of promises from 1.14's first review (Mythos's blue-team report): each
of the fifteen promises an owner relies on, under each condition that can break it, judged again at this build with the
earlier verdicts left out, and any promise 1.15's documents and screens add. It also asked for every rule that mutes,
suppresses or deletes something, with the promise it can break and whether the owner is told. Mythos judged 418 cases
across 34 promises: 169 hold, 119 fail and say so on a screen in time, 108 fail without a word on a screen when it
matters, and 22 only a phone can settle. Of those 108, the documents state 91 as limits; the other 17 are among its
findings below.

None of the three reports found a way past the PIN, a forged evidence bundle that the verifier passes against Apple's
built-in root, or evidence reaching anyone but the owner's own iCloud. gpt6.2-astra's two reasons to hold the build are
real, and both were in 1.14 too: readings from a tripwire that is switched off can be signed into a later event, and the
2 GB storage limit can remove a photo that exists nowhere else before photos iCloud has. The developer shipped 1.15 (94)
as reviewed, with both first among 1.16's fixes, and corrected the documents the reviews found wrong before publishing
1.15.

## Review 1: `3e9fa51`, 2026-12-11

| Finding | Report and ID | Its severity | What was done |
|---|---|---|---|
| A tripwire that is switched off goes on carrying its last readings, and Vision's carry over between sessions, so an event can carry another session's readings: a Touch event with Motion off can show a motion graph from Test sensors, signed with the record. | gpt6.2-astra, gpt6.2-astra-2 | High | Confirmed; in 1.14 too. Planned for a later release: every monitor's readings cleared at each start, and only running monitors' readings taken. The trip list, the times and the photos are right. |
| The 2 GB storage limit removes sustained-activity photos before photos iCloud has, and marks none of them lost when it never uploaded; a slow Vision trip's comparison picture, never uploaded, leaves with its event's photo; past the 1 GB allowance and offline, files that could still upload go before files that never will; a file a clean-up already deleted from iCloud is treated as a copy iCloud has. | gpt6.2-astra, gpt6.2-astra-1; Mythos 5.2, mythos-21, mythos-22 and mythos-43 | Critical (gpt6.2-astra); Low to Medium (Mythos) | Confirmed; all in 1.14 but the allowance's part, new with 1.15. The order of removal is stated (SECURITY.md, "flood records before ordinary incidents"), and the comparison picture's removal is as designed (ADR 0081, decisions 5 and 6). Planned for a later release: files with no other copy last, and each one's removal said. |
| The App Store description says the photo or clip follows each event's record; past an armed session's 1 GB allowance, the later events' files stay on the phone. | gpt6.2-astra, gpt6.2-astra-3 | High | Confirmed, made untrue by 1.15. Planned for a later release: the description is rewritten with 1.16; the event's own screen says so when it happens. |
| What's New said a full Event Log "no longer drops the start of a long tamper"; the log spares the armed session's first 50 incidents, so a long tamper that begins after 50 others in the same session can lose its start. | gpt6.2-astra, gpt6.2-astra-4 | High | Fixed in 1.15's documents: What's New says "while armed, a full Event Log no longer drops the session's first records." |
| Another device's Home drops an armed phone at any interruption, even after the phone reports it resumed. | gpt6.2-astra, gpt6.2-astra-5 | Medium | As designed (ADR 0113, decision 2). Revisiting it, with Home's refresh, is planned for a later release. |
| The description says Guided Access is required to arm by default; the first arm on a new install goes ahead without it. | gpt6.2-astra, gpt6.2-astra-6 | Medium | As designed (ADR 0010), and the first arm records it. Planned for a later release: the description is rewritten with 1.16. |
| Test sensors says "Nothing is recorded", while its readings could reach a later event. | gpt6.2-astra, a wrong claim | not rated | Not changed: nothing is recorded when it runs; the fix for the readings above makes it true of later events too. |
| Two camera flags are read on the main thread without the camera's lock. | Gemini 4 Neon, gemini-4-neon-1 | Medium | Confirmed in the code, with no visible effect (at worst one Vision frame uncounted, or a notice late). Planned for a later release. |
| While the disarm keypad is open, the front camera's screen flash is not drawn, though the app still raises the brightness and waits for it between 20 and 30 seconds after the last key. | Gemini 4 Neon, gemini-4-neon-2 | Medium | Confirmed, the same in 1.14 (the white is left out on purpose so that it never covers the keypad). Planned for a later release: no flash asked for while the keypad is up. |
| The alert extensions read and write the burst rule's record without a lock, so pushes handled at the same instant could all sound. | Gemini 4 Neon, gemini-4-neon-3 | Medium | Confirmed in part: if it happens, a few more alerts than three sound, never fewer. Planned for a later release. |
| The App Review notes' short version stopped at 1.8.2 while the full notes said it was up to date; the README's first line called Malinois "covert". | Gemini 4 Neon, gemini-4-neon-4 | Medium | Fixed in 1.15's documents: the full notes say the short version is brought up to date if App Review asks; the README's first line no longer says "covert". |
| Repairing an alert subscription of the wrong shape saves over it without deleting it first, which real iCloud may refuse. | Gemini 4 Neon, gemini-4-neon-5 | High | Not confirmed: nothing shows iCloud refuses such a save, a refusal would show as a failed setup tried again every five minutes, and only a build signed for the app's container can write such a subscription. Planned for a later release: delete, then save. |
| Leaving Malinois again and again during the arming countdown was not under the cap of five that an armed session's departures have, so someone holding the unlocked phone, with Guided Access off or its Side Button option on, could fill the status entries and send an alert each time. | Gemini 4 Neon, gemini-4-neon-6 | Medium | Confirmed. Left out of its report until its fix shipped. Fixed in 1.16: departures during countdowns in a row, and during calibration before its Calibrated card, are recorded and alerted the first five times, then one entry says later ones are not, until a new count starts (ADR 0115's amendment of 2026-12-15). Tests: `Item276CountdownLapseCapTests.testTheSixthLapseWritesTheEntryAndLaterOnesNothing`, `Item276CountdownLapseCapTests.testTheCountGoesOnThroughCancelAndARMAgain`. |
| A crafted attestation in a bundle slows the Mac verifier: its test for repeated keys grows with the square of the input. | Gemini 4 Neon, gemini-4-neon-7; Mythos 5.2, part of mythos-37 | Medium | Already known (1.13's third review, glm-5.3-23; 1.14's page). Planned for a later release. |
| A two-camera capture that fails both ways says only "Rear camera unavailable"; a running two-camera setup is rebuilt without its settling time. | Gemini 4 Neon, gemini-4-neon-8 and gemini-4-neon-9 | Low | Confirmed, the same in 1.14 (the event records both failures; no harm shown from the second). Planned for a later release. |
| An iCloud outage's length, in its closing entry, can include time with no network at all. | Gemini 4 Neon, gemini-4-neon-10 | Low | As designed (ADR 0112, decision 5(b): a beat skipped offline counts for nothing and ends nothing). A change is a decision for a later release. |
| A stop between a full log's removal and the session's note can lose the note. | Gemini 4 Neon, gemini-4-neon-11 | Medium | Confirmed, narrower than reported (the signed list of removals is saved first). Planned for a later release. |
| Smaller rare cases: three reads of whether a PIN exists at launch; an error set where it is not shown; a sealed Keychain read taken as no Early-Access membership (dormant while the program is open); a synced event left in the refused list until the log changes; a ramped siren's retry cancelled to full volume. | Gemini 4 Neon, gemini-4-neon-12 to gemini-4-neon-16 | Low | Confirmed. Planned for a later release. |
| The Mac verifier follows a top-level link in an unpacked folder, orders revisions by the bundle's unsigned index and checks repeated keys one by one. | Gemini 4 Neon, gemini-4-neon-17 to gemini-4-neon-19 | Low | Confirmed; none shown to pass a forged bundle. Planned for a later release. |
| A camera runtime error's text is logged as public. | Gemini 4 Neon, gemini-4-neon-20 | Low | Confirmed, the same in 1.14: Apple's generic text, no evidence or account detail. Planned for a later release. |
| The privacy policy does not list Face ID and Touch ID among what the app accesses. | Gemini 4 Neon, a wrong claim | not rated | Not changed: the policy says where they are used and what is stored, a marker with no biometric data in it. |
| The privacy policy's "a device label you optionally set" leaves out the model's name, sent when the label is blank; its effective date was 1.14's. | Gemini 4 Neon, wrong claims; Mythos 5.2, mythos-4 | Low | Fixed in 1.15's documents: the policy names the model's name, and its date is set when 1.15's policy is published. |
| README's unit-test note says one Keychain test skips on an unsigned build; others fail there. | Gemini 4 Neon, a wrong claim | not rated | Confirmed in part, in the private README only (the release always builds signed). Planned for a later release, with the tests' skips. |
| The README and the App Store walkthrough point to a submission checklist that is not there. | Gemini 4 Neon, a wrong claim | not rated | Not confirmed: the file is in the private repository; the review folder left it out. |
| SECURITY.md spoke of 1.8's TestFlight in the present tense. | Gemini 4 Neon, a wrong claim | not rated | Fixed in 1.15's documents. |
| The description's "retires the oldest automatically" is looser than the log's order of removal. | Gemini 4 Neon, a wrong claim | not rated | Planned for a later release: the description is rewritten with 1.16. |
| The support page misses 1.15's line about screen recording and its offer to verify iCloud access. | Gemini 4 Neon, a wrong claim | not rated | Fixed in 1.15's documents. |
| The public README's figures and its wrong-PIN row predate 1.15. | Gemini 4 Neon, a wrong claim | not rated | Fixed in 1.15's documents: the guide's length and the wrong-PIN row; the list of reviewing models is as the developer chose. |
| The in-app purchase's description, read from the App Store Connect walkthrough, leaves out Vision. | Gemini 4 Neon, a wrong claim | not rated | Not confirmed: that file is historical; the live description is 45 characters and ends "and more". |
| The release gate's ThreadSanitizer pass runs one of 1.15's 36 new test classes. | Gemini 4 Neon, its tests section | Medium | Confirmed. Planned for a later release: the concurrency-heavy classes added to the pass, as its own rule asks. |
| 27 test files still read the project's source. | Gemini 4 Neon, its tests section | Medium | Already known: 41 such tests were left in on purpose in 1.15, each for a reason, and the rest moved to the release's static checks. |
| No screen or store text says another device needs Malinois installed and opened once before it can alert. | Mythos 5.2, mythos-1 | Medium | Confirmed; the support page says it. Planned for a later release: one clause on the screens, and in the description with 1.16. |
| The public README says each pure function is "tested on its own"; three of 1.15's have no test of their own. | Mythos 5.2, mythos-2 | Medium | Fixed in 1.15's documents and its release tools: "most tested on their own". |
| Home's "(N new)" counts the owner's own disarm press, and leaves out the status entries that matter most. | Mythos 5.2, mythos-3 | Low | Confirmed for the first part; the second is as designed (ADR 0018, decision 1). Planned for a later release: the owner's own disarm not counted. |
| "Approached" reads wider than a sensor that sees a few centimetres. | Mythos 5.2, mythos-5 | Low | Fixed in 1.15's documents: the public README says "comes within a few centimetres of the top of its screen"; the description with 1.16. |
| Home shows no REC badge for the second or two the camera takes to stop after a disarm. | Mythos 5.2, mythos-6 | Low | Confirmed. Planned for a later release. |
| The public README's "exactly one change", its line count and its list of frameworks fall short; the release tools' README lists the export without some folders. | Mythos 5.2, mythos-7 | Low | Fixed in 1.15's documents and its release tools: two changes named, the Mac verifier in the line count, iCloud Keychain's one item. The tools' README is planned for a later release. |
| In Stealth and Alert the screens name one cause of the siren; a trip while the connection is gone sounds it too, and so does a trip whose evidence cannot upload while the Wi-Fi shows connected, which sounds until the PIN. | Mythos 5.2, mythos-8 | Medium | Stated in SECURITY.md and the README; fixed in 1.15's documents: the public README's row names both. Planned for a later release: the screens' words, and the upload's alarm ended when an upload next lands. |
| A clip still recording at a forced restart is attached to nothing and deleted after 30 days. | Mythos 5.2, mythos-9 | Medium | Stated as a limit (the loss: the README and SECURITY.md). Planned for a later release: the file tied to its event when the clip starts. |
| On the owner's other device, a long handling's first copies are the first to go, and no pull brings them back. | Mythos 5.2, mythos-10 | Medium | Confirmed, the same in 1.14. Planned for a later release: other devices' flood copies go first. |
| With the rear camera and the screen turned away, the person recorded is shown nothing, while the App Review notes say recording is always indicated. | Mythos 5.2, mythos-11 | Medium | Fixed in 1.15's documents: the privacy policy and the App Review notes say the indicator is on the screen. |
| Smaller gaps on Home and in the log: the line after a re-arm nobody watched is cleared by that re-arm; two 1.15 entries are cut to one line; a siren that could not start is said only in memory; an armed device shows nothing for another device's alert. | Mythos 5.2, mythos-12 to mythos-15 | Low | Confirmed. Planned for a later release. |
| The arming list's gaps: "Nothing to fix." before the ARM tap's iCloud check answers, and with the Guided Access requirement switched off; no line for a low battery; Proximity on an iPad never trips. | Mythos 5.2, mythos-16 to mythos-19 | Low | Confirmed. Planned for a later release. |
| After a reinstall no screen says so until the next arm. | Mythos 5.2, mythos-20 | Low | Stated in SECURITY.md; it needs the iPhone's passcode. Planned for a later release: a line while the entry is owed. |
| Past the 1 GB allowance an event's row reads "iCloud synced", and the allowance's entry is untrue on an install never verified. | Mythos 5.2, mythos-23 | Low | Confirmed, new in 1.15. Planned for a later release. |
| Sharing an event the phone never signed sends no ZIP and says nothing. | Mythos 5.2, mythos-24 | Low | As designed (ADR 0080, decision 1). |
| "Free up iCloud space" writes no entry when its answer is late, and its entry counts events looked at, not deleted. | Mythos 5.2, mythos-25 | Low | As designed for now (ADR 0084, its correction made for 1.15); the count's fix is planned for a later release. |
| After an outage, older events' records wait behind newer events' files. | Mythos 5.2, mythos-26 | Low | Confirmed. Planned for a later release. |
| SECURITY.md said the flood rule is set so an ordinary burglary is not misread; a phone carried without pause reaches it. | Mythos 5.2, mythos-27 | Low | Fixed in 1.15's documents: SECURITY.md gives the two thresholds and the carried phone. |
| The support page says every wrong PIN on the armed screen is recorded; one typed during a capture is lost if Malinois stops first. | Mythos 5.2, mythos-28 | Low | Fixed in 1.15's documents. |
| With Malinois inactive under Control Centre, without Guided Access, its black cover hides the REC badge. | Mythos 5.2, mythos-29 | Low | Confirmed in part (iOS's own indicator stays); whether a capture runs then needs a phone. Planned for a later release. |
| The rare and adversarial rest: `--root` still named Apple; a quiet trip right after the owner's own return; the notice of iCloud copies found deleted living in memory only; the stage's author not checked; Settings visits pushing status entries out; a PIN replaced through Forgot PIN? with no entry; a launch before the first unlock; the verifier's smaller points; the release gates' smaller points; Guided Access's own Touch option; short microphone losses; a faded flood warning; what forgetting the PIN costs; a flood's photo removed unmarked; and smaller gaps. | Mythos 5.2, mythos-30 to mythos-46 | Low to Medium | Already known for some (1.14's page: `--root`, the Settings visits, the verifier's points); the faded warning as designed. The launch before the first unlock is unconfirmed, with a test on a phone. The rest planned for a later release or stated as limits. |
| 1.14's What's New says the arming screen lists "anything that won't work". | Mythos 5.2, mythos-47 | Low | Not changed: 1.15's What's New replaces it and does not carry the word. |
