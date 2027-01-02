### pr-review
- time: 2027-01-02T08:59:54Z
- run: 53275313920
- mode: write
- status: RUN_UNSET
I reviewed ukiyo-p/ukiyo#136 and posted an approve-ready review on GitHub. It found no blockers.

**Verdict**: approve-ready - no blockers.
reviewed: e3a950438203

**What the PR does:** it changes one file, `.github/workflows/okf-review-metadata.yml` (34 lines added, 34 removed). Certification now runs on a push to `main` instead of `pull_request_target`. For each pushed commit, the workflow asks GitHub which PRs it belongs to. It keeps only a PR whose merge commit is that exact commit and whose base branch is `main`. It then takes that PR's changed `docs/**/*.md` files and uses the PR's merge date as the review date.

**What I checked:**
- **Batched merges:** if one push brings in several merge commits, for example from a merge queue, each PR is still found.
- **No loop:** the certification commit the workflow pushes itself belongs to no merged PR, so it re-triggers the workflow but certifies nothing.
- **Unchanged parts:** the certification rules, the checkout step and the signer-app token step are the same as in #135, which was approved earlier today.

**Before merging:** the PR's own checklist says the signing app's federation policy must allow the `push` event. If it doesn't, the token step will fail visibly rather than skip silently. The PR author also notes that the merge-commit matching can only be proven by a real merge that changes a document. The script was only run against stubbed API responses.

No review threads needed resolving (0 resolved). Nothing was skipped.

## Summary
- Reviewed 1, skipped 0 of 1 PRs; 0 critical, 0 issues.
- ukiyo-p/ukiyo#136 — https://github.com/ukiyo-p/ukiyo/pull/136 (review: https://github.com/ukiyo-p/ukiyo/pull/136#pullrequestreview-6589149718)
- **Files:** added a `PR_REVIEW_OK` entry to `memory/logs/2027-01-02.md`; scratch files in `/tmp`.
- **Notification:** sent the one-line summary through `./notify`.
- **Your action:** update the signer app's federation policy to allow `push` for this workflow, then merge.
