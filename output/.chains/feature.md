✅ Feature Built - ukiyo-p/ukiyo

*Feature Built - 2026-12-15 - ukiyo-p/ukiyo*

**OKF producer validation no longer rejects the PR that fixes the document**

Ukiyo's docs carry an "OKF" provenance header - a small YAML block at the top of each file recording who wrote it, which version it is, and whether a human has reviewed it. A CI check enforces the rules around that header on every PR touching `docs/`. The check was reading the *old* copy of each changed file with the same rulebook it applies to the new copy, so any file predating OKF was reported as "missing YAML frontmatter" - against the very PR that adds the header. Thirteen of the sixteen docs in the repo are in that state, which meant every documentation PR was guaranteed to fail before anyone read it.

Why this matters:
Documentation work is stuck behind that false failure. Issue #38 (metadata leakage and client-side key boundaries) has to edit the security architecture and threat model docs; #32 (restore drills) and #16 (export and recovery metadata) touch the recovery playbook and the data model. All four files are legacy docs with no header, so all three issues are unshippable no matter how good the writing is. The fix is three lines and clears the whole category at once.

What was built:
- `.github/workflows/okf-producer-validation.yml`: records the error count before parsing the base revision of each changed doc and discards whatever that parse appended. Three added lines, one file, no validation rule changed or relaxed.

How it works:
The workflow's inline Python keeps a single shared `errors` list and calls the same `parse()` on both revisions. `parse()` reports defects as a side effect, so base-revision defects were indistinguishable from head-revision ones. Marking the list length before the base call and truncating back to it afterwards separates the two without touching any rule: a document that already has a header produces no base errors, so its version-increase, timestamp-advance and certification-reset comparisons run exactly as before. Verified by extracting the workflow's own script from the YAML and executing it against scratch commits - adding a compliant header to a legacy doc went from fail to pass, while five genuine defects (claiming prior review, missing `id`, date-only timestamp, version decrease, version bump without resetting certification) still fail. Two false positives removed, six true positives kept.

What's next:
#38 becomes buildable and is the only open P1 with no dependencies. The push also settles a stale assumption: this run's GitHub App token *can* write `.github/workflows/` files, so #35 (release workflow) and #46 (contract suite in CI) are no longer blocked on token scope. Separately, PR #34 is now conflicting and gates five issues - rebasing it is the highest-leverage human action on the repo right now.

PR: https://github.com/ukiyo-p/ukiyo/pull/55

🔗 https://github.com/ukiyo-p/ukiyo/pull/55