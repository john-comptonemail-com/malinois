# Reviews

Every review here was made by an AI model. No person from outside has reviewed Malinois's code or its security.

From 1.12, each release's full reviews are published here: the reports other AI models wrote, as they wrote them, and
a page for each release saying what was done about each finding. From 1.17, the page comes with the release and says how
many findings are held back. The reports follow once the fixes planned from them are out.

**How a full review works.** Before a release is archived, a clean copy of its code and documents goes to reviewers
from several AI vendors: the app's source and tests, the public documents, the decision records and the release tools.
It has no development notes and no earlier reviews, and its prompt names only the work still planned for the release,
so each review starts fresh. Each reviewer gets one of three prompts: a structured one with a checklist; an open one
that sets out the threat model and leaves where to look to the reviewer; or a short brief with no checklist, such as one
that asks only to work out what Malinois guarantees and show how those guarantees fail, or, from 1.14, one written for
its reviewer. The short brief was the developer's idea. In 1.12's second review, its reviewer was the only one of three to
find a defect in the code. Every finding is then checked against the code. A
confirmed finding is fixed with a test that fails before the fix and passes after it, and the fixes are reviewed again
before the build is tested on devices. 1.17 had three large reviews before its full review. They were made by Claude
Opus 5.6, the model that also writes the code. 1.18 had one, read by GPT-6.3 Astra and, in smaller part, by Claude.

**Before 1.12.** Before 1.3 came out, with its build already in testing, the developer asked for a review of the whole
app from scratch. It found that Sound stopped listening after the first clip, with nothing in the log; 1.3 fixed it.
When the app had 1,000 tests, the developer asked whether any had never failed. The answer took 745 deliberate breaks
of the app's code, which showed 50 places that no test covered; each of them has a test now.

**What is here.** The reports are as the reviewers wrote them, with only details of the Mac they ran on taken out: its
file paths, its time zone and its simulators' IDs. The line above each one is ours; it leads to the release's page. They
are not corrected: a finding the check did not confirm is still in its report, and the release's page says why nothing was
done about it. The developer can leave a finding that is still open out of its report until its fix ships; the release's
page then says so. When a later release settles a finding that stood open, its row on the page gets a dated line. The old
words stay.

- [1.12](1.12/README.md): four full reviews, eleven reports.
- [1.13](1.13/README.md): three full reviews, eight reports.
- [1.14](1.14/README.md): four full reviews, eleven reports.
- [1.15](1.15/README.md): one full review, three reports.
- [1.16](1.16/README.md): one full review, five reports; and the look at build 96, two reports.
- [1.17](1.17/README.md): three large reviews, eighteen shorter looks and one full review by five models; its reports come later.
- [1.18](1.18/README.md): 54 looks at its parts, one large review, and one full review by six models; its reports come later.

## Other reviews by AI models

In this list "this document" is [SECURITY.md](../SECURITY.md), where the list stood until 1.18.

Reviews made beside those of each release, and what each changed. All were made by AI models: no person from outside has reviewed Malinois's code or its security so far. A review by one would be enthusiastically welcomed; [Report a security issue](../SECURITY.md#report-a-security-issue) says where to send it. A finding still open is added once its change ships.

- **A review of 1.7.1** (October 2026, by an AI model): a damaged lockout value can no longer lock the PIN pad for good; the PIN check and its lockout run on one thread; an interruption is recorded before the flag that marks it; a record when the motion sensor stalls; a Voice Control step before the first arm; every test run fails on a skipped test (1.8.1). Each GitHub Release's notes end with the suite's test line (from 1.8).
- **First feedback on the source** (October 2026, by an AI model): the log was not tamper-evident, and the cloud merge was logical, not cryptographic. The professional-adversary tier says so in plain words (1.8.1); since 1.10 the phone signs its records with a key Apple certifies, which anyone can check with the Mac verifier.
- **Tiered recommendations** (October 2026, by an AI model): the retry sweep sends incidents before status entries; a reinstall leaves a status entry; the readers of iCloud records are fuzz-tested; the README says to turn on Advanced Data Protection for iCloud copies only your devices can read; the release notes carry a build manifest (1.8.1). A duress PIN is not taken for now.
- **A critique of the README** (October 2026, by an AI model): the decision records are published with an index, and the README has a reviewer's map and its invariants (1.8); the plans section went (1.8.1).
- **A follow-up on this document** (October 2026, by an AI model that had reviewed it before): why the tamper-evident log chain was removed and what replaced it, the status of the CloudKit Console observation, and a key to the review labels (1.8.1); the debug symbols on each GitHub Release (from 1.8); the tier summaries in the threat model and this section (1.11).
- **An adversarial audit of 1.8** (October 2026, by an AI model; fourteen findings, none critical or high): evidence pushes ask for iOS's extra running time from their first step; the log records a PIN change and Guided Access ending while armed (1.8.1); a burst of tamper alerts arrives quietly after its first three; each record's account binding reaches the disk before its journal line, and old bindings are pruned; more settings changes leave a record (1.8.2); "Before you arm" says to turn Guided Access's Side Button off (1.11).
- **Readings of 1.11's source** (November 2026, by AI models): Share no longer waits without end for the signed evidence ZIP: after a minute it goes without it, and the event's screen says so; an event whose journal line can't be written is reported on Home like any other journal failure; two event logs set aside in the same second no longer collide; five values the event store may change only from its file queue are checked for that in test builds (1.12). The README now says which iOS versions Malinois needs, where to report what you find, why this repository starts at 1.2, and that the app sends nothing about how it's used; it shows three screenshots, and "Try it out" mentions Test sensors (1.12).
- **Readings of 1.15's source** (December 2026, by GLM 5.3 Flash, DeepSeek V4.1 Flash and MiniMax M3.1 Flash): this document says that the order of one event's uploads holds within one run of the app, and that the Apple Watch can show a relayed alert twice after a stop at the wrong moment; the README no longer speaks of a reviewers' consensus, and says that the decision records name files this repository does not have (1.16).
