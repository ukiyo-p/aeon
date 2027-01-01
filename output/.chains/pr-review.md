### pr-review
- time: 2027-01-01T23:02:12Z
- run: 53213050829
- mode: write
- status: RUN_UNSET
# PR Review: ukiyo-p/aeon#140

PR 140 ("feat: read SKILL.md frontmatter with one shared YAML parser") has one new issue at head `e2d7f4f2`, so it's **discussion-needed** rather than ready to approve. The review is posted as a comment with one inline finding.

**Verdict**: discussion-needed
One issue: YAML implicit typing reaches the cache attributes, which the reader this replaces always treated as literal text. Not a blocker, because no skill declares `cache:` yet. It should be fixed before #112/#113 give it a caller.

**Findings** (mirrored as inline comments):
- [ISSUE] scripts/skill_frontmatter.py:141 - `salt: 2026-01-01` is now rejected (`expected a scalar, found date`), so the cache step fails closed. `salt: 1.10` and `salt: 010` are rewritten to `1.1` and `8`, so a salt bump can leave the cache key unchanged and restore a stale cache. The old reader passed all three through as literal text. Load the cache attributes as strings, or reject non-string values with a "quote it" error, and add tests for these forms.

reviewed: e2d7f4f2d90f

**What I checked**
- **Eligibility:** the helper returned `review:bot-different-model`. The head is new since the last review (that one was at `114f2f28`). No coderabbitai, copilot or claude review was posted in the last 30 minutes.
- **Claimed fixes:** both rework replies on the earlier findings hold at `e2d7f4f2`:
  - The BOM strip is now the ASCII escape `\ufeff`, and no added line in the diff has a non-ASCII character.
  - YAML parse and duplicate-key errors are reported only when the frontmatter names `pre`, `post` or `cache`.
- **Reproduced:** I ran `skill_frontmatter.py --records -` on a test file: a date salt produces a `bad` record, and `restore-keys: 1.10` comes out as `1.1`.
- **Tests:** `test_skill_frontmatter.py` passed 64/64. `test_skill_hooks.sh` was **not** re-run, because the command needed approval.
- **Threads:** the thread cleanup resolved 0. The three earlier threads on `scripts/skill_frontmatter.py` stay open because the new review cites that file again.

## Summary
- Reviewed 1, skipped 0 (drafts: 0, bots: 0 [same-model 0], dup-SHA: 0, bot-reviewed-recently: 0) of 1 PRs. Total: 0 critical, 1 issues.
- ukiyo-p/aeon#140 — https://github.com/ukiyo-p/aeon/pull/140 : discussion-needed (review 6586591714, recorded at `e2d7f4f2d90f`).
- Skipped: none.
- Logged `PR_REVIEW_OK` to `memory/logs/2027-01-01.md` through `scripts/skill-log.sh` (run 53213050829). One combined notification was sent. No repo files were changed; the scratch files were under `/tmp`, and the temporary worktree has been removed.
- **Follow-up:** `pr-rework` should make the cache attributes load as literal strings and add tests for date, float and octal salts. After that, re-review the new head.
