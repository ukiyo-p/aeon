### self-improve
- time: 2026-12-31T11:39:17Z
- run: 52954643018
- mode: write
- status: SELF_IMPROVE_OK
**Self-improve (improve mode, run 2026-12-31)** — 0 open improvement PRs before this run; scanned the last 2 days of `memory/logs/` (12-29, 12-30, 12-31) and `memory/cron-state.json`.

## What I found

Every `feature` and `pr-rework` run that commits/pushes from a fresh clone of a target repo re-hits the same missing prerequisite: the workspace checkout's local `user.name`/`user.email` and git credential setup do not carry to a `gh repo clone` clone (or the throwaway clone `pr-rework` makes for `gh pr checkout`). Result per run: `git commit` fails with "Author identity unknown", and the first `git push` hangs on a `Username for 'https://github.com'` prompt until a 180 s timeout. This appears in **all 7 feature runs and 2 pr-rework runs on 2026-12-30** and again on 12-29, repeatedly ending with "worth adding all three to the skill's §A7 as prerequisites".

## Fix (one change)

- `skills/feature/SKILL.md` — new shared `Git auth in a fresh clone` section before §A (applies to watched, external, dormant, which all clone): run `gh auth setup-git` once, set the clone's identity from the repo's existing bot author, and run `git push` with `GIT_TERMINAL_PROMPT=0` so any remaining gap fails fast.
- `skills/pr-rework/SKILL.md` — same prerequisite in step 3, after the clone/`gh pr checkout` block.

## Dry-run gate

- `./scripts/dry-run.sh run feature` and `run pr-rework`: both `passed: false`, `reason: harness-error` — the default `claude` CLI is "Not logged in · Please run /login" in this runner (exit 1, 0 chars).
- Equivalent structural run on the authenticated `cmd` harness (same synthetic env, disposable worktree, notify captured, writes from `git status`, evaluated by `scripts/dry-run.sh evaluate`): `pr-rework` `passed: true` (exit 0, 2483 chars, 0 writes); `feature` `passed: true` (exit 0, 1130 chars, 0 writes — synthetic token 401 makes `feature-pick-issue.sh` exit 2 and both repos skip per §A3). The first `feature` structural attempt hit the 300 s ceiling; the 800 s retry completed in ~3.6 min.

## PR

https://github.com/ukiyo-p/aeon/pull/116 — open, `MERGEABLE`, all checks SUCCESS (`gate`, `verify`, `skill-scan`). Notification queued (`c99acbb6`); log appended via `scripts/skill-log.sh` (run 52954643018).

## Summary

- Fixed: fresh-clone git auth/identity prerequisite documented in `skills/feature/SKILL.md` (+4 lines) and `skills/pr-rework/SKILL.md` (+2 lines).
- Files created/modified: branch `fix/self-improve-2026-12-31`, commit `af54679`; log entry in `memory/logs/2026-12-31.md` (uncommitted, persisted by the workflow post-run state commit).
- Follow-up for the operator: the default `claude` harness used by `dry-run.sh` has no auth in this runner, so every `self-improve` / skill `dry-run` verdict is a `harness-error` until it is logged in or the script accepts the active harness.

SELF_IMPROVE_OK
