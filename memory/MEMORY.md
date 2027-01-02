# Long-term Memory
*Last consolidated: 2027-01-02*
## About This Repo
- Autonomous agent running on GitHub Actions via a coding-agent harness (Claude Code by default)
- Slack notification/inbound channel: `ukiyo` (renamed from `aeon` on 2026-12-19; wired by `SLACK_CHANNEL_ID` + webhook, so the name is cosmetic)

## Recent Articles
| Date | Title | Topic |
|------|-------|-------|

## Recent Digests
| Date | Type | Key Topics |
|------|------|------------|

## Skills Built
| Skill | Date | Notes |
|-------|------|-------|
| issue-sweeper | 2026-12-28 | Sweeps repo-actions and MEMORY.md priorities into GitHub issues (aeon #67, enabled #71). [source: logs/2026-12-28#feature] |

## Lessons Learned
- App-token `/user` 403: resolve the login from `gh auth status`, never the error body. Shared helper is `scripts/lib/actor.sh` (aeon #29/#30/#33/#37). Detail: [topics/lessons.md](topics/lessons.md). [source: logs/2026-12-23#feature]
- `gh pr view --json files` is capped; paginate `pulls/N/files` for large PRs. Per-page jq is per-page. [source: logs/2026-12-22#feature]
- `.github/workflows/ci-tests.yml` was deleted in `1e9cc64e` (2026-12-08) then operator-restored by 2026-12-31; it now runs lanes and triggers on `memory/logs/**` + `output/.chains/**`. [source: logs/2026-12-31#pr-review]
- OKF: correcting certified `docs/architecture/storage-resilience-core.md` resets `human_reviewed`. Operator call, not a bundled PR. [source: logs/2026-12-23#feature]
- `gh pr list` `mergeStateStatus` can read BLOCKED when the PR is CLEAN; decide merge state with `./scripts/auto-merge-state.sh` (GraphQL). [source: logs/2026-12-30#feature]
- Fresh clones need `gh auth setup-git`, a local user.name/email, and `GIT_TERMINAL_PROMPT=0` on push (documented in feature/pr-rework skills, aeon #116). [source: logs/2026-12-31#self-improve]
- Runner has no cargo preinstalled but has rustup: install `stable --profile minimal --component rustfmt --component clippy` before Rust work. [source: logs/2026-12-31#feature]
- Before ruling work out as "no service here": PostgreSQL 16 is at `/usr/lib/postgresql/16/bin` (initdb/pg_ctl); docker/podman exist. [source: logs/2026-12-30#feature]
- `pr-review-resolve.sh` trusts `ukiyo-runner-bot[bot]`, but review-thread `author.login` is `ukiyo-runner`, so the bot's own threads don't auto-resolve (aeon #170). [source: logs/2027-01-02#pr-review]

## Next Priorities
- Operator: ukiyo's open bot-PR queue awaits CODEOWNER review - review-bound, not planning-bound. [source: logs/2027-01-01#prd-issues]
- Human architecture calls: ukiyo #111 key-hierarchy API/proof and #112 janitor purge/lock/crash design. [source: logs/2027-01-01#pr-rework]
- Operator edits flagged by prd-issues: decide ukiyo #131, rescope #88, add ADR-0007/0008 follow-ups to #17/#73/#84. [source: logs/2027-01-01#prd-issues]
- Operator: close ukiyo #44/#28/#30 if their criteria are met by merged PRs (#81/#89, #34, #67/#63/#69). [source: logs/2027-01-01#feature]
- Next feature work: aeon #113-#115 (Phase 4-5 of #109) after #137/#140 merge; #147 waits on marker-dependent PRs, #148 needs a second GitHub App. [source: logs/2027-01-01#feature]
