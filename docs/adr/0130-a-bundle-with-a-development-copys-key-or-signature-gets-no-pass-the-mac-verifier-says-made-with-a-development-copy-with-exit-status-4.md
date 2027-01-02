# ADR 0130: A bundle with a development copy's key or signature gets no PASS: the Mac verifier says MADE WITH A DEVELOPMENT COPY, with exit status 4

- **Status:** accepted by the developer, 2026-12-24, and as changed, 2026-12-27. It
  supersedes in part ADR 0070's section 6, "Then PASS (exit status 0) or the problems (1)", for a bundle that
  checks out against Apple's root and has a development copy's key or signature in it.
- **Date:** 2026-12-26

## Context

Apple certifies a key for every copy of Malinois, the ones that its developer installs from Xcode among them. Such a copy can be
changed to sign anything. The verifier named the difference on its KEYS line only: the verdict was PASS and the exit status 0, as for a
copy from the App Store, so whoever read the verdict or the status alone saw no difference. The developer asked whether the verifier has to accept such a key at
all.

Two more things misled a reader. The report gave eight of a key's 64 characters, too few to compare. And where macOS judges no
certificate at all, as in a restricted shell, a genuine bundle was reported as one whose certificates do not hold.

## Decision

1. **A verdict of its own.** A bundle that checks out against Apple's root ends in MADE WITH A DEVELOPMENT COPY, with exit status 4, when
   a development copy made at least one key or signature in it. The line under the verdict says so and says not to rely on the bundle;
   the paragraph under that begins "This result shows:". One such key or signature anywhere is enough, whichever signed the event.
2. **What counts:** a key of Apple's development environment, and, whatever the environment, a key or a signature of a build that is of
   any other kind on Apple's list (from iOS 27, numbered 0 to 10) than the App Store's and TestFlight's. Malinois is given out by those
   two alone, so every other is a copy that only its developer can have made. A signature that states no kind, and a kind that Apple may
   add later, keep the PASS.
3. **The order.** Problems come first (status 1), then a root that is not Apple's (ADR 0119, status 3), under which the word "development"
   is that root's owner's, then this verdict. `MalinoisVerifier.verdict(applesRoot:development:)` is the one place that picks it.
4. **The keys can be compared.** The KEYS part prints each certified key's whole ID, and how many signatures here each kind of build
   made with it. THE EXPORT prints the whole ID of the key that signed the export, and says that this is the one to compare with the
   sender's: a report can list other keys whole, and a match with one of those shows nothing.
5. **No answer is not a finding.** Before it reads a bundle the verifier asks macOS about Apple's own root, as it asks about a key. If
   macOS doesn't confirm even that, the verifier says that macOS gave no answer, that nothing was checked, and to run it from the
   Terminal app, with exit status 2. Nothing in a bundle changes that question, so a forged certificate is still named as one.

## Consequences

- A script needs one rule: 0 is a pass, and nothing else is.
- A phone that had both kinds of copy in turn gets no PASS while a development key or signature is in its signature file. An iPhone set up
  from such a phone's backup gets none either, though no development copy ever ran on it: the backup brings the old keys' certificates
  and signatures along, not the keys themselves.
- An earlier verifier prints PASS for such a bundle. SECURITY.md and the public README say to use the newest.
- A pass still doesn't show that the App Store's copy signed: a TestFlight build passes, and before iOS 27 a signature states no kind of
  build. SECURITY.md says so.
- Not taken: a warning line under PASS, which a reader of the verdict alone misses (ADR 0119 gave up the same); status 3 for both, since
  under a foreign root Apple vouches for nothing at all; asking only the key that signed the export or the event, since the check also
  takes other keys' word for what left the log; an option to let development copies pass, which a sender could tell a reader to use.
