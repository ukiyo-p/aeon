### pr-review
- time: 2027-01-02T04:38:23Z
- run: 53249084173
- mode: write
- status: RUN_UNSET
## ukiyo-p/aeon#161: refactor: stop reading old review receipts and model markers (#147)

**Verdict**: discussion-needed
reviewed: b3f7b2652566

The removal itself is correct. But the PR changes behaviour, and nothing tests the new behaviour.

**Findings** (also posted as inline comments):
- [ISSUE] scripts/tests/test_handover.sh:214 - the PR deleted the tests for the old readers instead of rewriting them to check the opposite. Nothing now proves that an old `<!-- aeon-review: -->` receipt or `<!-- aeon-model: -->` body marker is ignored. If a later edit brought either reader back, an unreviewed head could count as `approved` and CI would still pass. Suggested fix: `state_is 'an old approve-ready receipt no longer counts' none ...` in `test_handover.sh`, and in `test_pr_review_skip.sh` a bot PR that has only a same-model body marker should still come out as `review:bot-unknown-model`.

**Other checks at this head:**
- **Author and prior reviews:** the skip helper returned `review:human`, and the PR had no earlier reviews, so it was eligible.
- **Tests:** I ran six suites against the PR head and all pass: handover, pr-review-skip, rewrite-model-labels (16/16), aeon-review-gate, dev-loop-review and pr-review-resolve. CI had `test`, `gate` and two smoke jobs still pending when I checked; everything that had finished passed.
- **Leftover references:** a search for the old names found only `docs/decisions/ADR-0001` (the PR body says the accepted record was left alone on purpose) and `scripts/tests/lib/scenario.sh`. That file's receipt fixture belongs to the dev-loop-proof gate, which reads issue comments rather than `handover.sh`, so this change doesn't affect it.
- **Left out as a nit:** the comment above the workflow step in `.github/workflows/diel-cloud.yml` still says the placeholder is stamped into "PR receipts".

## Summary
- Reviewed 1, skipped 0 of 1 PRs: ukiyo-p/aeon#161 — https://github.com/ukiyo-p/aeon/pull/161, discussion-needed, 0 critical, 1 issue.
- Posted the review with its inline comment through `scripts/dev-loop-review.sh submit`: https://github.com/ukiyo-p/aeon/pull/161#pullrequestreview-6588078952. The thread cleanup step closed 0 threads.
- Sent one notification (queued 5a12efc2).
- Wrote the log entry to `memory/logs/2027-01-02.md` with status `PR_REVIEW_OK`. Scratch files are in `/tmp`, and the temporary worktree is removed.
- **Next step:** the author adds the negative tests and pushes; the next run reviews the new head.
