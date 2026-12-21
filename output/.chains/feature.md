✅ Feature built - ukiyo-p/aeon

*Feature Built - 2026-12-21 - ukiyo-p/aeon*

**The duplicate-PR gate can now see this account's PRs**

`scripts/feature-open-pr.sh covered` is what stops a scheduled feature run from opening a second PR for work already in review. Under a GitHub App installation token - the mode every run here uses - its author filter has been matching nothing, so only the "does this branch already exist" half of the gate ever ran. This fixes the actor resolution and tightens the issue match that the fix exposes.

Why this matters:
The feature skill has logged this as FEATURE_GATE_WEAK for nine consecutive runs, and pr-review logs the same root cause for `scripts/dev-loop-review.sh`. The diagnosis in those logs was slightly off and the real behaviour is worse: `gh api user` 403s for an App token but prints the API error body on stdout while exiting 1, so the script's `[ -n "$actor" ]` fallback never fired. The `--author` filter became a JSON blob, `gh pr list` accepted it and answered `[]` - indistinguishable from "no open PRs". Measured on ukiyo-p/ukiyo with this run's token: 0 visible PRs before, 3 after (#67, #66, #52). A duplicate PR on work already under review was one scheduled run away.

What was built:
- `scripts/feature-open-pr.sh`: resolve the actor from the exit status of `/user`, then from `gh auth status` - which names an App bot as `<app-slug>[bot]` without `/user` and prefers the active account when several are logged in - then `github-actions[bot]`. A `valid_login` guard sits beside the existing `valid_repo`/`valid_num` so a mis-parsed value can never reach `--author`, and the resolved login goes to stderr so a run log shows which identity the gate used.
- The issue match now requires one of GitHub's nine closing keywords on the same line as `#N`, instead of `#N` anywhere in the title or body.
- `scripts/tests/test_feature_open_pr.sh`: the stub reproduces a real 403 (error body on stdout, exit 1) and answers `gh auth status`; new cases for App-mode resolution, the active account beating the first listed, a `gh` that marks no active account, `/user` still winning when readable, the stderr report, all nine keywords, a bare mention not covering, and the heading false positive.

How it works:
The two halves had to change together. While the author filter matched nothing, "any `#N` in the body counts as covering N" was harmless; with the filter working, any PR of ours that merely named an issue would have blocked that issue from being built. ukiyo-p/ukiyo#67 says "Relates to #30" and would have covered #30 outright, and on 2026-12-17 a PR naming #54 as a dependency nearly skipped the build of #54 for the same reason. The same-line rule is not decoration either: with `\s*` the gap spanned newlines, so a heading ending "What this does not close" claimed the `#30 …` heading two lines below it - a live false positive found by running the fix against the real API rather than by reading the regex. Verified live: `covered ukiyo-p/ukiyo feat/dek-generation-contract 60` now exits 0 on #66, which says `Closes #60`, while `covered ukiyo-p/ukiyo test/migration-crash-local-fs 30` exits 1 with #67 open. Three mutations run and reverted, and the keyword loop caught an earlier draft's `fixes?`, which parses as "fixe" plus an optional "s" and never matched `Fix #42`.

What's next:
Two follow-ups named in the PR rather than bundled in. `scripts/dev-loop-review.sh`'s `review_actor()` has the identical `/user`-403 shape and the identical wrong answer - receipts exist at the head SHA but `reviewed` counts none, so PRs get re-reviewed - but its contract fails closed on any non-403 error, so it needs its own tests. Separately, `.github/workflows/ci-tests.yml` does not exist in this repository even though CONTRIBUTING.md lists `ci-tests` as a gate and `run_ci_lane.sh --check` expects the file, so the `scripts/tests/` suites are not enforced on PRs here; lane 4 was run locally instead (11 of 11 suites pass) and shellcheck is green. All four checks on the PR pass and it is mergeable-clean.

PR: https://github.com/ukiyo-p/aeon/pull/29

🔗 https://github.com/ukiyo-p/aeon/pull/29