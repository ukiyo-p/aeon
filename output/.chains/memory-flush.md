### memory-flush
- time: 2027-01-02T06:23:49Z
- run: 53259666007
- mode: write
- status: RUN_UNSET
Scanned the single in-window log (2027-01-02). Today's activity was routine `pr-review` runs on aeon #159, #160, #161, #162, and #170, with one durable finding: GraphQL review-thread comments show `author.login` as `ukiyo-runner`, while `scripts/pr-review-resolve.sh` only trusts `ukiyo-runner-bot[bot]`/`ukiyo-runner-bot`/`github-actions[bot]`/`aeonframework` — so the bot's own `[ISSUE]` threads stay open. I verified this directly on aeon #170 (both threads are authored by `ukiyo-runner`) and recorded it in `memory/topics/lessons.md` with a one-line index in `MEMORY.md`.

Nothing stale to prune: no Open Improvement PRs section existed (`gh pr list --search "improve:"` returned empty), Next Priorities remain current, and MEMORY.md is within budget (~3.1 KB, 37 lines). Run logged via `scripts/skill-log.sh` and watermark stamped.

## Summary
- Promoted lesson about the `ukiyo-runner` review-thread login variant to `memory/topics/lessons.md` and `memory/MEMORY.md`.
- Verified the finding against aeon #170 review threads.
- Logged `MEMORY_FLUSH_OK` to `memory/logs/2027-01-02.md` and ran `memory_prep.py stamp`.
