### pr-review
- time: 2027-01-02T08:12:51Z
- run: 53270537415
- mode: write
- status: RUN_UNSET
I reviewed PR #135 in ukiyo and approved it with no findings.

## ukiyo-p/ukiyo#135: ci: certify OKF documents with the reviewer app

**Verdict**: approve-ready - no blockers.
reviewed: eacee99df759

The PR changes one workflow file, `.github/workflows/okf-review-metadata.yml` (12 lines added, 8 removed). Instead of using the `ukiyo-bot` private key, it now gets a token from the `ukiyo-reviewer` app by logging in with GitHub's workflow identity (workload federation).

- **Trigger change is safe:** the trigger moves from `pull_request` to `pull_request_target`. The job only runs when the PR was merged, checks out `main`, and never checks out or runs PR code. So running with secrets under `pull_request_target` doesn't expose them to PR authors.
- **Failure mode is safe:** under `pull_request_target`, the run's ref is the PR's base branch. A PR merged into a branch other than `main` can't get a token, because the federation policy trusts `main` only. Certification is skipped rather than marking unreviewed documents as accepted.
- **Pinned action checks out:** commit `acaece7d` matches tag v3.5.0 of `actions/create-github-app-token`. That version supports this login when `client-id` is given without `private-key`, and the job's `id-token: write` permission is set, which it needs.
- **Token is narrow:** contents write and pull-requests read, on this repo only. The commit author is now `ukiyo-reviewer[bot]`, and the certification rules are unchanged.

Before merging, you need to do two admin steps from the PR checklist, or certification will fail and documents will stay `proposed`:
1. Add the `GH_REVIEWER_CLIENT_ID` secret to the repo.
2. Add a federation policy on `ukiyo-reviewer` covering this workflow file and branch `main` (including `pull_request_target` if the policy filters by event). The action only supports this login for a private app owned by the same organization as the repo; I couldn't check from here whether `ukiyo-reviewer` is.

Reviewed 1, skipped 0 (drafts: 0, bots: 0 [same-model 0], dup-SHA: 0, bot-reviewed-recently: 0). Resolved threads: 0. Total: 1 PRs, 0 issues.

## Summary
- Reviewed ukiyo-p/ukiyo#135 — https://github.com/ukiyo-p/ukiyo/pull/135: approve-ready, 0 critical, 0 issues, recorded at `eacee99df759` (review https://github.com/ukiyo-p/ukiyo/pull/135#pullrequestreview-6588977221).
- There were no review threads left to resolve.
- Sent the PR Review notification and added a `PR_REVIEW_OK` entry to `memory/logs/2027-01-02.md`.
- No repo files were changed apart from the log entry.
