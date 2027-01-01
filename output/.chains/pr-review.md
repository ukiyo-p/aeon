### pr-review
- time: 2027-01-01T22:49:31Z
- run: 53211457010
- mode: write
- status: RUN_UNSET
## PR Review: ukiyo-p/aeon#140, "feat: read SKILL.md frontmatter with one shared YAML parser"

**Verdict**: discussion-needed
Two issues. The reader now requires the whole frontmatter to be strict YAML, which is wider than the hook contract it replaces. The invisible U+FEFF flagged at 88dd3dc is still there. Neither is a blocker.

**Findings** (mirrored as inline comments):
- [ISSUE] scripts/skill_frontmatter.py:257 - A YAML error or duplicate key in *any* frontmatter field becomes a hook error. A skill that declares no hooks but has a common unquoted `description: Use when: the user asks` (ScannerError) or a repeated `tags:` now fails validate-config invariant 8. If the skill is pack-imported, the message is the wrong one: "imported from a skill pack but declares metadata hooks" (`validate-config.js:920` counts `errors` as declarations, and `:931` fires before the errors print). Once #112/#113 wire the runtime, the same `bad` record fails `pre` for that skill. The old readers ignored non-hook keys. Either scope the error to the case where `pre`/`post`/`cache` is present (or the document cannot be located at all), or name it as a frontmatter-validity rule and word the D6 message correctly.
- [ISSUE] scripts/skill_frontmatter.py:100 - `lstrip(...)` still has a literal invisible U+FEFF, and so does `scripts/tests/test_skill_frontmatter.py:376`. This breaks the PR's "Diff is ASCII-only" claim and the repo's no-non-ASCII constraint. The earlier thread has no rework reply. Use the ASCII escape instead (backslash, then `ufeff`, inside the quotes) in both places.

reviewed: 114f2f28d136

**What I checked at 114f2f28:**
- **Tests:** all pass.
  - `test_skill_frontmatter.py`: 62/62 OK
  - `test_skill_hooks.sh`: PASS (oracle 20/20, marshal 20/20, `--key` 960/960)
  - `validate-config.test.js`: 68/68
- **Finding 1 reproduced:** I ran `analyzeSkillHooks` on a fixture tree with two skills whose `description:` has an unquoted colon. The repo-owned skill gets `FAIL ... frontmatter is not valid YAML: ScannerError`. The pack-imported skill gets the wrong D6 message, "declares metadata hooks".
- **Claimed fix confirmed:** the earlier memoisation finding (`collect` in a subshell) is fixed. The cache is gone, and the new review no longer cites that path, so the resolver closed that thread.

**Skip checks:**
- The helper returned `review:bot-different-model`.
- No review from the 30-minute bot list (coderabbitai, copilot-pull-request-reviewer, claude) was found.
- No earlier verdict exists at this head.

## Summary
- Reviewed 1, skipped 0 (drafts: 0, bots: 0 [same-model 0], dup-SHA: 0, bot-reviewed-recently: 0).
- ukiyo-p/aeon#140 — https://github.com/ukiyo-p/aeon/pull/140: discussion-needed - 0 critical, 2 issues.
- **Posted:** the review through `scripts/dev-loop-review.sh submit` (https://github.com/ukiyo-p/aeon/pull/140#pullrequestreview-6586530812), with 2 inline comments on the finding lines.
- **Resolved threads:** ukiyo-p/aeon#140 1 (the outdated `skill-hooks.sh` memoisation thread).
- **Notify:** sent one combined message.
- **Logged:** `memory/logs/2027-01-01.md` via `scripts/skill-log.sh` (`PR_REVIEW_OK`, run 53211457010).
- **Files:** the only repo change is the log entry. Scratch files are in `/tmp`, and the temporary worktree is removed.
- **Follow-up:** `pr-rework` needs to either scope the YAML-validity errors to hook declarations or make them an explicit rule with the right D6 message, and replace the two literal BOM characters with the ASCII escape.
