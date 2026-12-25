## PR Review — 2026-12-25

Ran the REVIEW branch (default; empty `${var}`, so every repo in `memory/watched-repos.md`). All seven open PRs were skipped, so no reviews were posted and no notification was sent.

**Scope and result**

| Repo | Open PRs | Reviewed | Skipped |
|------|----------|----------|---------|
| ukiyo-p/ukiyo | 4 (#79, #78, #77, #75) | 0 | 4 |
| ukiyo-p/aeon | 3 (#46, #43, #42) | 0 | 3 |

Every open PR is authored by `ukiyo-runner-bot[bot]` and none carries an `<!-- aeon-model:... -->` marker in its body (verified two ways: a direct read of each body, and a grep for `aeon-model` across all bodies and commit messages — no hits; none of the bodies contains `<!--` at all). Under the bot skip rule that is `bot-unknown-model`, so all seven skip before any diff fetch. No receipt was emitted for any PR, and nothing was posted to GitHub.

**Why the result differs from yesterday's identical-looking skip**

Today's PR #47 (`fix: export AEON_MODEL and run pr-review on vibe with DeepSeek`) changed two things: the runner now exports `AEON_MODEL`, and `pr-review` runs on the `vibe` harness with `deepseek/deepseek-v4.1-flash`. `$AEON_MODEL` in this run resolves to `deepseek/deepseek-v4.1-flash` — no longer empty. So this skip is driven purely by the **missing marker**, not an empty model id.

The rule is unchanged: a bot PR is reviewable only when its body names a *different* model. None of the seven does, so all skip. PR #47's own body anticipates exactly this — "Already-open bot PRs without an `<!-- aeon-model:... -->` marker will still be skipped as `bot-unknown-model` until new PRs are opened." The export fix landed 2026-12-25T11:32Z, after all seven PRs were created, so none could have carried the marker.

**What to watch on the next run.** `feature` still runs on grok (`grok-4.7`), and `scripts/tests/test_aeon_model_export.sh` asserts feature's model differs from pr-review's. The next `feature`-opened PR should therefore end with `<!-- aeon-model:grok-4.7 -->` and be reviewable here as `bot-different-model`. If a PR created after 11:32Z still lacks the marker, that is a real `feature` skill bug rather than a timing artifact — the previous log entry raised the same re-check and it remains open.

No `dev-loop-review.sh submit` calls were made, so no receipts exist to hand to a later chain step.

## Summary

- **Branch**: REVIEW (default; empty `${var}` → all watched repos).
- **Repos scanned**: ukiyo-p/ukiyo, ukiyo-p/aeon. 7 open PRs, 0 reviewed, 7 skipped as `bot-unknown-model`.
- **Skipped**: ukiyo-p/ukiyo#79/#78/#77/#75, ukiyo-p/aeon#46/#43/#42 — all `ukiyo-runner-bot[bot]`, no `aeon-model` marker.
- **Files modified**: `memory/logs/2026-12-25.md` — appended a second `### pr-review` block recording this run (mode, targets, skips, the marker-vs-empty-model distinction, and the re-check note).
- **Notification**: none (skill rule: if every PR is skipped, log only).
- **Follow-up**: re-check on the next run whether a `feature` PR opened after 2026-12-25T11:32Z carries `<!-- aeon-model:grok-4.7 -->`; absence would confirm a `feature` receipt bug.
