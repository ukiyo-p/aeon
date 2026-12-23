✅ Feature built - ukiyo-p/aeon

*Feature Built - 2026-12-22 - ukiyo-p/aeon*

**The review gate now knows who it is**

`scripts/dev-loop-review.sh` decides whether a PR has already been reviewed by looking for a receipt-bearing review from "this account". It resolved that account from `GET /user`, and when that 403'd it assumed `github-actions[bot]`. Under the GitHub App installation token this fleet runs on, `/user` always 403s and reviews are posted as `ukiyo-runner-bot[bot]` - so the receipt filter was keyed on a login that owns nothing, on every PR.

Why this matters:
`reviewed` answered "not reviewed yet" for commits this account had already receipted, which is the answer that posts a second review over an existing one. `pr-review` has logged the workaround on five runs since 2026-12-19: it stopped trusting the helper and re-confirmed dedup by hand against the reviews API every time. The same wrong actor breaks the gate from the other side - `verify` reads back the single receipt a bounded repair pass is authorized by, found none, and failed with `expected exactly one receipt-bearing GitHub review, found 0`. #29 fixed this exact shape in `feature-open-pr.sh` and named this file as the follow-up; this is that follow-up.

What was built:
- `scripts/dev-loop-review.sh`: `review_actor()` resolves through `gh auth status` when `/user` 403s (the active account wins when several are logged in), keeps `github-actions[bot]` as the fallback for a token that cannot answer either, adds a `valid_login` shape guard so a mis-parsed value can never reach the receipt filter, prints the login it settled on to stderr, and still fails closed on any non-403 error.
- `scripts/tests/test_dev_loop_review.sh`: 8 new cases - App-token `reviewed`, App-token `verify`, a plain Actions token still resolving to `github-actions[bot]`, active-account selection, `/user` still winning when readable, an unparseable `auth status`, the reported login, and the fail-closed path unchanged. The stub `gh`'s 403 now prints the API error body on stdout the way the real CLI does.

How it works:
Measured live rather than assumed: `gh api user` → HTTP 403, `gh auth status` → `ukiyo-runner-bot[bot]`, `repos/ukiyo-p/ukiyo/pulls/69/reviews` → one receipt with `user.login = ukiyo-runner-bot[bot]`, `user.type = Bot`. The suite passes; then, with the pre-fix script restored, it fails at `reviewed on an App token missed the app bot receipt` - the production defect reproduced in a test, not a test artefact. `bash scripts/lint-shell.sh` → OK, no finding at or above error on either changed file. 123 insertions / 15 deletions, 2 files.

What's next:
`scripts/state_store.sh`'s `_read` still trusts `github-actions[bot]` plus author association - same root cause, separate change. Once #29 merges, both helpers should share one actor-resolution function instead of two copies of the same `auth status` parse; not done here to avoid editing a file an open PR owns. Note `.github/workflows/ci-tests.yml` still does not exist in this repo, so lane 8 is not enforced on the PR and was run locally.

CI: all four checks SUCCESS (`gate`, `shellcheck`, both Aikido), `mergeStateStatus=CLEAN`. CODEOWNER approval outstanding.

PR: https://github.com/ukiyo-p/aeon/pull/30

🔗 https://github.com/ukiyo-p/aeon/pull/30