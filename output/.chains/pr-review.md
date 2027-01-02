### pr-review
- time: 2027-01-02T08:29:14Z
- run: 53272232465
- mode: write
- status: RUN_UNSET
I reviewed PR #135 and approved it with no findings. This is the current head, a1a570aab5c4, pushed after this morning's review at eacee99, which is now dismissed.

**ukiyo-p/ukiyo#135** (ci: certify OKF documents with the signing app)

**Verdict**: approve-ready - no blockers.
reviewed: a1a570aab5c4

What I checked in `.github/workflows/okf-review-metadata.yml`:
- **Trigger:** switching to `pull_request_target` on `closed` is safe here. The job checks out `main` only, and it runs only on merge (`merged == true`). No code from the PR is checked out or run. The only PR values it reads are the number and `merged_at`, both passed through `env`, so there is no expression injection.
- **Action pin:** `actions/create-github-app-token@acaece7d` is the tag `v3.5.0`. That version's `action.yml` says that with `client-id`, `id-token: write` and no `private-key`, it gets the token by signing in with GitHub Actions OIDC. It also provides the `app-slug` output that the commit step uses.
- **Token scope:** the token is limited to `contents: write` and `pull-requests: read`. Dropping `repositories:` is fine, because it defaults to the current repo.
- **Review threads:** the PR had none, including none claiming a rework fix, and none needed resolving.

I left one minor point out of the review. The commit email `<slug>[bot]@users.noreply.github.com` has no numeric user-ID prefix, so commits won't link to the bot account on GitHub. The old workflow had the same issue, and it doesn't affect whether the workflow works.

The PR only works after the admin steps in its "Before merging" checklist are done: create the signer app, add the `GH_SIGNER_CLIENT_ID` secret, add the app to the ruleset bypass list, and add the federation policy. Until then, certification fails and documents stay `proposed`. This review doesn't check any of those settings.

## Summary
- Reviewed 1, skipped 0 of 1 PRs. Total: 0 critical, 0 issues.
- ukiyo-p/ukiyo#135 — https://github.com/ukiyo-p/ukiyo/pull/135: approve-ready at a1a570aab5c4, posted as an APPROVE review (https://github.com/ukiyo-p/ukiyo/pull/135#pullrequestreview-6589035494). Resolved threads: 0.
- Notification queued with `./notify`. Log entry added to `memory/logs/2027-01-02.md` with status `PR_REVIEW_OK` (run 53272232465).
- Scratch files, not in the repo: `/tmp/pr135-body.md`, `/tmp/pr-review-notify.md`, `/tmp/pr-review-log.md`.
- Follow-up: an admin needs to finish the PR's "Before merging" checklist before merging.
