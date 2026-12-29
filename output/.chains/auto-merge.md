## auto-merge

- **Mode:** live
- **Repos:** ukiyo-p/ukiyo (12 open PRs), ukiyo-p/aeon (0 open PRs)
- **Merged:** none
- **Queued:** none
- **Skipped:** all 12 ukiyo PRs — #101 and #100 by size cap (1501 / 1740 lines, no `auto-merge-large`), #98, #90, #89, #86, #85, #83, #82, #81, #80, #79 by `mergeStateStatus=BLOCKED` (awaiting required CODEOWNER review)
- **Retry-capped:** none
- **Totals:** merged=0 queued=0 qualified=0 considered=12 retry_capped=0
- **Verdict breakdown:** `AUTO_MERGE_SKIP: 0/12 qualifying (behind=0 blocked=10 failing=0 draft=0 already-queued=0 author-blocked=0 size-blocked=2 retry-capped=0 review-blocked=0)`
- All 12 PRs passed the non-merge gates (allowlisted author, non-draft, non-fork, base `main`, checks SUCCESS, no opt-out labels, no auto-merge request, not in a merge queue); state file updated (`last_run: 2026-12-29T18:36:23Z`, `prs: {}`, `jq empty` valid); no notification sent (nothing merged, no retry-cap hit).

## Summary
Ran the auto-merge skill against both watched repos. No PR qualified: every open ukiyo-p/ukiyo PR is `mergeStateStatus=BLOCKED` awaiting CODEOWNER review (and #100/#101 also exceed the 500-line cap without the `auto-merge-large` label). Updated `memory/topics/auto-merge-state.json` and appended the `### auto-merge` entry to `memory/logs/2026-12-29.md`. Follow-up for the operator: the 12-PR backlog is blocked on human CODEOWNER review.
