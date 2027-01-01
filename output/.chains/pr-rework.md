### pr-rework
- time: 2027-01-01T22:54:18Z
- run: 53212237460
- mode: write
- status: RUN_UNSET
I reworked ukiyo-p/aeon#140 and pushed one fix commit, e2d7f4f2, to its branch. The gate classed it `rework:blocked`, with two unresolved review threads. I addressed both.

- **BOM strip:** `scripts/skill_frontmatter.py` and its test had a literal invisible U+FEFF in the code. Both now use the ASCII escape `\ufeff`, so the PR's ASCII-only claim holds.
- **YAML error scope:** a YAML error or duplicate key anywhere in the frontmatter used to count as a hook error. It is now reported only when the document names `pre`, `post` or `cache`. I added two tests: an unquoted `description: Use when: ...` and a repeated `tags:` no longer fail a skill that declares no hooks.

**Tests:** `test_skill_frontmatter.py` passes 64/64 and `validate-config.test.js` passes 68/68. I did not run `test_skill_hooks.sh`.

I replied to each fixed thread with `**Rework**: fixed in e2d7f4f2 ...`. That includes the BOM finding, which appeared as two duplicate threads. I resolved nothing, so the next `pr-review` run will check the fixes.

I recorded the handover with `handover.sh`, appended the run log (`PR_REWORK_OK`), and sent the notification.

## Summary
- Reworked: https://github.com/ukiyo-p/aeon/pull/140 (0 critical, 2 issues).
- Files changed on the PR branch: `scripts/skill_frontmatter.py`, `scripts/tests/test_skill_frontmatter.py`.
- Files changed in this checkout: `memory/logs/2027-01-01.md`.
- Follow-up: the next `pr-review` run should verify the fixes and close the two threads.
