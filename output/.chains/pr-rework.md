### pr-rework
- time: 2027-01-01T22:42:49Z
- run: 53210967079
- mode: write
- status: RUN_UNSET
I fixed one of the two open findings on ukiyo-p/aeon#140 and left the other for a human. I could not run `scripts/tests/test_skill_hooks.sh` because the run needed approval for it.

## PR Rework: ukiyo-p/aeon#140

The gate returned `rework:blocked` with two unresolved `[ISSUE]` threads.

- **Fixed (`scripts/skill-hooks.sh:180`):** the memoisation never worked, because `collect` always runs inside `< <(...)` subshells. I removed the cache, its `mktemp` dir and EXIT trap, and the "one read per run" comment. I also removed the matching "memoised" phrase in `CHANGELOG.md`. Pushed as `114f2f28` and replied on the thread.
- **Not fixed (`scripts/skill_frontmatter.py:100` and `scripts/tests/test_skill_frontmatter.py:376`):** the literal U+FEFF should be written as `"\ufeff"`. The Edit tool can't tell the invisible character from the escape, and `sed -i` was refused. The thread is open with no reply. A human needs to make that two-line change.

I recorded the handover, cleared the answered label, appended the log entry (`PR_REWORK_PARTIAL`) and sent a warn-level notification.

## Summary
- Reworked https://github.com/ukiyo-p/aeon/pull/140: 0 critical, 1 issue fixed and pushed (`114f2f28`).
- Files changed on the PR branch: `scripts/skill-hooks.sh`, `CHANGELOG.md`.
- Follow-up for a human: write the BOM as `"\ufeff"` in the two files above.
- Follow-up for a human: run `bash scripts/tests/test_skill_hooks.sh`.
- Log entry is in `memory/logs/2027-01-01.md`.
