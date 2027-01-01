### pr-review
- time: 2027-01-01T22:55:11Z
- run: 53212240597
- mode: write
- status: RUN_UNSET
## PR review: ukiyo-p/aeon#159

**refactor: run skill setup from SKILL.md hooks instead of per-skill workflow steps** (by macmiranda, human PR; `decide-pr` returned `review:human`)

**Verdict**: approve-ready - no blockers.
reviewed: 9f6833c46721

I found no CRITICAL or ISSUE problems. Nobody had reviewed this PR before, no threads claimed a fix, and 0 threads were resolved.

What I checked, at the head commit:
- **Idle gate:** the old `steps.idle.outputs.skip` is now `steps.skill_pre.outputs.skip` in all four places (Run, cron state, analyze, score), and no step uses it before `Skill pre` exists. `memory-flush-idle-gate.sh` exits 0 in every case and writes `skip=true` to the pre step's own output, so a skipped memory-flush still stops Run.
- **Post hooks:** `git archive "$GITHUB_SHA"` includes `scripts/`, `skills/` and `skills.lock` when it exists. `skill-hooks.sh` finds its root from where it sits, so the frontmatter, the hook scripts and the pack check all come from the commit the run started on. The checkout uses the default ref, which is `$GITHUB_SHA`, and other steps in this workflow already read files the same way.
- **Cache:** outputs only appear when `SKILL_HOOKS_EMIT_OUTPUT=1` is set. The arc-studio salt moving to `node24` matches `node-version: '24'`. `restore-keys` is only set for remotion, so canister-audit and arc-studio still never restore an older binary.
- **Skill name checks:** `steps.skilldir.outputs.dir` is the real directory name, so the legacy `weekly-aeoncard` key reaches `stage-weekly-card-rasterizer.sh` as `weekly-card`. Its name check (the same one in the arc-studio, canister-audit, remotion and vuln-scanner stage scripts) still matches.
- **Fail-closed risk:** `Resolve skill cache` and `Skill pre` now run for every skill, so a frontmatter reader warning on any skill would fail that skill's job. `validate-config.js` `analyzeSkillHooks` already reads every `skills/*/SKILL.md` through the same reader and fails on those errors, so this is caught before it reaches a run.
- **Tests:** the new `skillConditionedSteps` test covers `==` in both directions and ignores `!=`. The parity test now checks that no step names a skill and that the generic steps exist.

Some things I saw but did not post, because they are NITs or not defects:
- `Skill post` changed from `always()` to `!cancelled()`. A job that hits its timeout now skips the vuln-scanner evidence check, which only ever printed warnings.
- `arc-studio` is `mode: read-only` and declares a pre hook. The PR asks for the human review ADR-0001 D6 requires for that, so it is still open for you.
- The PR is stacked on #137, which is stacked on #140. Its base branch is `feat/skill-hook-scripts`, not `main`.

## Summary
- Reviewed 1, skipped 0 of 1 PRs. 0 critical, 0 issues.
- ukiyo-p/aeon#159 — https://github.com/ukiyo-p/aeon/pull/159: approve-ready at `9f6833c46721`. It was posted with `dev-loop-review.sh submit`: https://github.com/ukiyo-p/aeon/pull/159#pullrequestreview-6586561291
- Ran `pr-review-resolve.sh`: `resolved 0`.
- Sent one combined notification with `./notify -f`.
- Files: added a `pr-review` entry (status `PR_REVIEW_OK`) to `memory/logs/2027-01-01.md` with `skill-log.sh`. Scratch files are in `/tmp`.
- Follow-up: #159 can't merge until #140 and #137 do, and it still needs the human D6 review of the arc-studio read-only hook. The PR says live runs of the affected skills are still to come on the #115 PR.
