### pr-review
- time: 2027-01-01T22:34:16Z
- run: 53209773579
- mode: write
- status: RUN_UNSET
I reviewed ukiyo-p/aeon#140 at its new head and posted **discussion-needed**: 2 issues, no blockers. The PR's test suites pass when run locally.

## ukiyo-p/aeon#140 - feat: read SKILL.md frontmatter with one shared YAML parser

**Verdict**: discussion-needed
reviewed: 88dd3dc7bea7

**Findings** (also posted as inline comments):
- [ISSUE] `scripts/skill-hooks.sh:180` - The new per-process cache in `collect()` never works. Every caller runs `collect` in a `< <(collect ...)` subshell, so the cache directory is created and deleted on every call. A `bash -x ... check` run on a skill with a hook showed the reader running twice. The PR's comment promises "one read per run" (what ADR-0001 D2 asks for), and the code doesn't deliver it.
- [ISSUE] `scripts/skill_frontmatter.py:100` - The byte-order-mark strip uses a literal invisible U+FEFF character, and so does `scripts/tests/test_skill_frontmatter.py:376`. That contradicts the PR's "Diff is ASCII-only" claim and the no-non-ASCII rule. If an editor drops the character, the strip silently does nothing. The fix is to write `"\ufeff"` instead.

**Checks at 88dd3dc:**
- No bot reviewer posted in the last 30 minutes. The skip helper returned `review:bot-different-model`.
- There were no unresolved review threads and no unchecked "fixed" claims from pr-rework. Thread cleanup ran and resolved 0 threads.
- `python3 scripts/tests/test_skill_frontmatter.py`: 62/62 OK.
- `bash scripts/tests/test_skill_hooks.sh`: PASS (oracle 20/20, the bash and node callers agree 20/20, `--key` matches on 970/970 fields).
- `node --test scripts/validate-config.test.js`: 67/68. The one failure ("shipped repo declares no hooks") came from a test skill I added to a temporary copy to trace the reader calls. The PR code passes it without that skill.

## Summary
- Reviewed 1, skipped 0 of 1 PRs. 0 critical, 2 issues.
- ukiyo-p/aeon#140 — https://github.com/ukiyo-p/aeon/pull/140 (review: https://github.com/ukiyo-p/aeon/pull/140#pullrequestreview-6586455171)
- Sent one notification with the review summary.
- Logged the run to `memory/logs/2027-01-01.md` as `PR_REVIEW_OK`. Temporary files are in `/tmp`, and the temporary copy of the PR and its branch have been removed.
- **Next step:** pr-rework, or the PR author, fixes the two issues. A new head will get a fresh review.
