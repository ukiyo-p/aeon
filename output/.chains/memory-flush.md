I'll read the memory-flush skill and follow it.The scan window is 2026-12-22 through today. I'll check open PRs and the topic index, then update memory from the logs.Open improvement PRs are empty. I'll replace the stale priorities and record the durable lessons from this window.I'll check line lengths against the budget, then write the flush log and stamp the watermark.Memory flush for 2026-12-22 through 2026-12-25 is done. Watermark stamped `2026-12-25`.

Promoted four lessons into `MEMORY.md`, with detail in `memory/topics/lessons.md`:

- App-token `/user` 403: resolve the login from `gh auth status`, never the error body. Shared helper is `scripts/lib/actor.sh`.
- `gh pr view --json files` is capped; paginate `pulls/N/files`.
- Do not restore `.github/workflows/ci-tests.yml` — deleted on purpose in `1e9cc64e`.
- Correcting certified `storage-resilience-core.md` resets OKF `human_reviewed`. That is an operator call.

Pruned the stale Next Priorities (Slack is already on `ukiyo`; skills are already enabled) and the 2026-12-18 PR-review block. No open `improve:` PRs, so that section stayed absent.

Next priorities now point at CODEOWNER review of the approve-ready PRs (ukiyo #75/#77/#78, aeon #42/#43/#46; #79 is discussion-needed) and a check that `aeon.yml` readers still resolve both names after #34 merged.
