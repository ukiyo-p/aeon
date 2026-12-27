## PR Review — 2026-12-27 (REVIEW branch)

**Verdict on this run: nothing to review — all 7 open PRs skipped.**

`${var}` was empty, so the run scanned every repo in `memory/watched-repos.md`: ukiyo-p/ukiyo (7 open) and ukiyo-p/aeon (0 open, empty list).

| PR | Head SHA | Skip reason |
|---|---|---|
| ukiyo-p/ukiyo#86 `fix(local-fs): list only blobs this adapter could have written` | 68d5f4d | `bot-same-model` |
| ukiyo-p/ukiyo#85 `feat(migration): reconcile a snapshot against what its resources hold` | 52f89ea | `bot-same-model` |
| ukiyo-p/ukiyo#83 `fix(migration): refuse to drain a copy into a failure domain its sibling holds` | ad2ff6b | `bot-same-model` |
| ukiyo-p/ukiyo#82 `feat(replication): refuse targets that cannot hold the copy being planned` | 19d9263 | `bot-same-model` |
| ukiyo-p/ukiyo#81 `feat: withhold quarantine when it would drop a blob below its policy` | 59c25ca | `bot-same-model` |
| ukiyo-p/ukiyo#80 `fix: record journal fields that contain record separators` | 859ac04 | `dup-SHA` |
| ukiyo-p/ukiyo#79 `fix(policy): count one resource as one verified replica` | 5e2a404 | `dup-SHA` |

Skips: 7 (drafts: 0, bots: 5 same-model, dup-SHA: 2, bot-reviewed-recently: 0). No drafts, no `no-review`/`do-not-merge`/`wip`/`blocked` labels.

**Why the five flipped:** they are `ukiyo-runner-bot[bot]` PRs whose bodies carry `<!-- aeon-model:deepseek/deepseek-v4.1-flash-1214 -->`. Yesterday `$AEON_MODEL` was `deepseek/deepseek-v4.1-flash` (missing the `-1214` suffix), so the helper returned `review:bot-different-model` and all five were reviewed; today the pin resolves to `deepseek/deepseek-v4.1-flash-1214`, so they match and are skipped. #80 (`grok-4.7` marker) and #79 (marker-less) would be reviewable on the model check, but both already carry receipt-bearing reviews at their current heads (859ac04 / 5e2a404, posted 2026-12-26T19:45Z).

**One thing worth the operator's attention:** ukiyo-p/ukiyo#81 was reworked today — its head moved 4ba3b9f → 59c25ca, and `dev-loop-review.sh reviewed` confirms no receipt at the new head. It is the only PR in the queue that is SHA-eligible; it is blocked from review purely by the same-model rule. The moment the model pin differs from `…-1214`, #81 is the first PR to re-review.

No notification sent (every PR skipped, per the skill's notify rule). Log entry appended to `memory/logs/2026-12-27.md` under `### pr-review`, status `PR_REVIEW_OK`.

## Summary

- Ran the REVIEW branch of `skills/pr-review/SKILL.md` (no `${var}`, so all watched repos).
- Listed open PRs across both watched repos; 7 on ukiyo-p/ukiyo, 0 on ukiyo-p/aeon.
- Applied the deterministic skip helper (`./scripts/pr-review-skip.sh decide …`) to all 7 PRs; every one skipped (5 `bot-same-model`, 2 `dup-SHA`), so no diffs fetched, no inline comments, no reviews submitted.
- Appended the run record to `memory/logs/2026-12-27.md` (the only file modified).
- Follow-up: none required from the operator; re-check #81 on the next run if the reviewer model pin changes.
