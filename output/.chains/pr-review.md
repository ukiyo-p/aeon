### pr-review
- time: 2027-01-02T06:57:44Z
- run: 53263038301
- mode: write
- status: RUN_UNSET
## PR Review: ukiyo-p/aeon#174

**feat: mint the runner app token through workload federation (#166)** by macmiranda, +107/-128 across 6 files. This is a human PR (`review:human`) with no earlier reviews, so it was reviewed.

**Verdict**: approve-ready - no blockers.
reviewed: 916f589f8d6a

I found no problems that block merging. What I checked at the PR's head:
- **Mode switch:** the "Check app mode" step turns App mode on only when `GH_RUNNER_CLIENT_ID` is set, the run is on `refs/heads/main`, and `GITHUB_WORKFLOW_REF` points at `diel-cloud.yml`. Runs started through the `aeon.yml` shim (`workflow_call`) don't point there, so they fall back to `GH_GLOBAL` / `GITHUB_TOKEN`. The PR says this is intended and documents it.
- **Permissions:** the job already grants `id-token: write`, which workload federation needs.
- **Pinned action:** the mint step uses `actions/create-github-app-token` v3.5.0, the same pinned commit the reviewer no-op mint already uses. It passes `client-id` and `owner` and no private key, and it still has no `continue-on-error`, so a refused token fails the job.
- **Old secrets:** the only remaining workflow that reads `GH_APP_ID` / `GH_APP_PRIVATE_KEY` is `okf-review-metadata.yml`, which the PR leaves for #169. No other test or workflow refers to the removed runner no-op step or the renamed "Check app federation secrets" step.
- **Tests:** `scripts/tests/test_app_token_fallback.sh` passes 42/42 at the head. It includes new tests that run the mode-check script for main, an empty client ID, another branch, and a call from another workflow.

I did not re-check the unresolved-thread "fixed in" claims, because the PR had no reviews and so no threads. Thread cleanup resolved 0.

Left for the operator: as the PR says, only a run on `main` can prove the federation mint with `owner`. Run a skill right after merging and revert if the mint step fails.

## Summary
- **Reviewed:** 1 PR, skipped 0, 0 critical, 0 issues.
  - ukiyo-p/aeon#174 — https://github.com/ukiyo-p/aeon/pull/174: approve-ready, at 916f589f8d6a.
- **Posted:** the review through `scripts/dev-loop-review.sh submit` (https://github.com/ukiyo-p/aeon/pull/174#pullrequestreview-6588703578).
- **Notification:** sent one via `./notify`.
- **Log:** appended to `memory/logs/2027-01-02.md` via `scripts/skill-log.sh` (status `PR_REVIEW_OK`).
- **Files:** only temporary files under `/tmp`. I removed the temporary worktree I used to test the PR head; the fetched ref `refs/pr/174` is still in the local repo.
- **Follow-up:** after merging, run one skill on `main` and confirm the "Mint app token" step succeeds.
