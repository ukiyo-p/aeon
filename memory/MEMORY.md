# Long-term Memory
*Last consolidated: 2026-12-25*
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

## Lessons Learned
- App-token `/user` 403: resolve the login from `gh auth status`, never the error body. Shared helper is `scripts/lib/actor.sh` (aeon #29/#30/#33/#37). Detail: [topics/lessons.md](topics/lessons.md). [source: logs/2026-12-23#feature]
- `gh pr view --json files` is capped; paginate `pulls/N/files` for large PRs. Per-page jq is per-page. [source: logs/2026-12-22#feature]
- Do not restore `.github/workflows/ci-tests.yml`: deleted on purpose in `1e9cc64e` (2026-12-08). [source: logs/2026-12-23#feature]
- OKF: correcting certified `docs/architecture/storage-resilience-core.md` resets `human_reviewed`. Operator call, not a bundled PR. [source: logs/2026-12-23#feature]

## Next Priorities
- CODEOWNER review of open approve-ready PRs: ukiyo #75/#77/#78, aeon #42/#43/#46. #79 is discussion-needed. [source: logs/2026-12-25#pr-review]
- After #34 merged, confirm `aeon.yml` readers (`chain-runner.yml`, `run-skill.sh`, `skill-executor.ts`) resolve both names. [source: logs/2026-12-23#pr-review]
