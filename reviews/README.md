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
Opus 5.6, the model that also writes the code.

**Before 1.12.** Before 1.3 came out, with its build already in testing, the developer asked for a review of the whole
app from scratch. It found that Sound stopped listening after the first clip, with nothing in the log; 1.3 fixed it.
When the app had 1,000 tests, the developer asked whether any had never failed. The answer took 745 deliberate breaks
of the app's code, which showed 50 places that no test covered; each of them has a test now.

**What is here.** The reports are as the reviewers wrote them, with only details of the Mac they ran on taken out: its
file paths, its time zone and its simulators' IDs. They are not corrected: a finding the check did not confirm is still
in its report, and the release's page says why nothing was done about it. The developer can leave a finding that is
still open out of its report until its fix ships; the release's page then says so.

- [1.12](1.12/README.md): four full reviews, eleven reports.
- [1.13](1.13/README.md): three full reviews, eight reports.
- [1.14](1.14/README.md): four full reviews, eleven reports.
- [1.15](1.15/README.md): one full review, three reports.
- [1.16](1.16/README.md): one full review, five reports; and the look at build 96, two reports.
- [1.17](1.17/README.md): three large reviews, eighteen shorter looks and one full review by five models; its reports come later.
