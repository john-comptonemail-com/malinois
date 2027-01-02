# ADR 0119: Under a root that is not Apple's, the Mac verifier's verdict is NOT CHECKED AGAINST APPLE, with exit status 3

- **Status:** accepted (the developer, 2026-12-18, on 1.16's security review by Mythos 5.2, its finding D1, and
  the wording; BACKLOG item 284). It supersedes in part ADR 0070's section 6, "Then PASS (exit status 0) or
  the problems (1) … Status 2 when nothing was checked", for a bundle that checks out under a root given with `--root`
  that is not Apple's as built in.
- **ADR 0130** (1.18) adds a fourth end, exit status 4, for a bundle that checks out against Apple's root with a development copy's
  key or signature in it. Under another root this record's verdict stands.
- **Date:** 2026-12-18

## Context

A reader may give the verifier a root certificate with `--root` in place of the Apple App Attestation Root CA built
into it (ADR 0068, ruling 2 (a)). Since BACKLOG item 281, under a root that is not, byte for byte, the built-in one,
the report names Apple nowhere and printed a line directly under PASS saying the result was not checked against Apple.
The verdict was still PASS and the exit status 0, the same as a genuine pass. Someone who forges a bundle and sends a
root certificate with it got a PASS from a reader who followed instructions to use `--root`, and a reader who reads only
the verdict, or a script that reads only the exit status, was misled.

## Decision

1. When the root given with `--root` is not Apple's as built in (its first certificate, the one macOS anchors the
   check on, is not byte for byte the built-in one: `MalinoisVerifier.isApplesRoot`), a bundle that checks out ends in
   the verdict NOT CHECKED AGAINST APPLE in place of PASS; directly under it, "The bundle checks out only against the
   root certificate given, which is not Apple's App Attestation Root CA as built into this verifier. Trust this result
   only if you downloaded that file from apple.com yourself, never if it came with the bundle or from its sender.";
   then the paragraph of what the check shows and cannot show, beginning "This result shows:" in place of "A pass
   shows:", with the root given named where Apple was (item 281's words).
2. The program then ends with exit status 3. Status 0 is a pass against Apple's root as built in, 1 means problems, 2
   means nothing was checked.
3. Under the built-in root, or a file whose certificate is the same, the output and the status are exactly as before.

## Consequences

- A bundle that checks out only under a root its sender supplied gets neither PASS nor a success status; a script that
  takes only 0 as success refuses it.
- A reader who checks against their own copy of Apple's root from apple.com still gets PASS and status 0: the copy is
  the same certificate.
- A script written for an earlier verifier that takes any status but 1 and 2 as a pass reads 3 as a pass; SECURITY.md
  and the public README name status 3.
- Not taken: the same verdict and status with a warning line only (item 281's change, which this replaces); refusing a
  root that is not Apple's, which would leave a bundle under any other root, the tests' own chain among them, with no
  check at all.
