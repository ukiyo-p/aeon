### self-improve
- time: 2027-01-01T11:24:23Z
- run: 53130643472
- mode: write
- status: SELF_IMPROVE_OK
## Self-improve (improve mode) - 2027-01-01

**Problem found in the Jan 1 feature log:** `feature` and `pr-rework` record the model that produced a PR via `./scripts/handover.sh record <target> <namespace> ...`, but `scripts/handover.sh` was committed mode 100644 while every other skill-invoked `./scripts/*.sh` is 100755. So `./scripts/handover.sh` exits 126 (Permission denied) in a fresh checkout — the Jan 1 feature run could not record `feature:model` on ukiyo-p/ukiyo#128, and recent feature PRs carry no model label. The skill snippets also passed `"$AEON_MODEL"` on the command line, which the harness permission layer refuses as shell variable expansion.

**Fix - PR https://github.com/ukiyo-p/aeon/pull/151:**
- `scripts/handover.sh`: executable bit restored (100644 -> 100755).
- `scripts/handover.sh record`: model id is now an optional argument, defaulting to `AEON_MODEL` read inside the script, so skills never put a shell expansion on the command line (explicit model, including empty, behaves as before).
- `skills/feature/SKILL.md` and `skills/pr-rework/SKILL.md`: `record` examples updated to `record <target> <namespace>`, with a note that the script reads `AEON_MODEL`.
- `scripts/tests/test_handover.sh`: two guards added — every `./scripts/*.sh` a skill markdown file invokes must be executable, and `record` with no model argument records `AEON_MODEL`. Both were proven load-bearing by mutation (chmod -x and dropping the default), then restored.

**Verification:** `bash scripts/tests/test_handover.sh` passed, `bash scripts/tests/test_aeon_review_gate.sh` passed, `shellcheck -x -S warning` clean on the changed scripts, `node scripts/validate-config.js` CLEAN, `bash scripts/lint-shell.sh` OK. Dry-run gate: `./scripts/dry-run.sh run feature` passed: true (exit 0, 1026 chars) and `./scripts/dry-run.sh run pr-rework` passed: true (exit 0, 1280 chars). Dry-run log residue in today's log was reverted before the commit.

SELF_IMPROVE_OK

## Summary
- Made `scripts/handover.sh` executable (100644 -> 100755) and let `record` default its model id from `AEON_MODEL`.
- Updated `skills/feature/SKILL.md` and `skills/pr-rework/SKILL.md` to drop the shell-expanded model argument.
- Added two regression guards to `scripts/tests/test_handover.sh`.
- Opened PR https://github.com/ukiyo-p/aeon/pull/151; notified; logged via `scripts/skill-log.sh`.
- Follow-up: `docs/handover-labels.md` was left untouched to preserve its OKF `human_reviewed` certification; the live `feature:model` label on PR #128 still needs a manual backfill.
