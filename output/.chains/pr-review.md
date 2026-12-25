I'll read the PR review skill and follow it.The skill is the default per-PR review branch with an empty scope, so I’ll read memory, recent logs, and the watched-repo list before reviewing open PRs.Watched repos are `ukiyo-p/ukiyo` and `ukiyo-p/aeon`. I’ll check the last two days of logs, then list open PRs.Six open PRs, all from `ukiyo-runner-bot[bot]`. `$AEON_MODEL` is empty, so the skill says to skip them as `bot-unknown-model`. I’ll confirm each head and that none carries a model marker.All six open PRs are from `ukiyo-runner-bot[bot]` with no model marker, and `$AEON_MODEL` is empty, so they skip as `bot-unknown-model`. I’ll log that and skip the notification.Reviewed 0, skipped 6 (bots: 6 [unknown 6]).

Every open PR is from `ukiyo-runner-bot[bot]` with no `<!-- aeon-model:X -->` marker, and `$AEON_MODEL` is empty, so the bot skip applies. No reviews posted, no notification sent.

Skipped:
- ukiyo-p/ukiyo#79, #78, #77, #75 (bot-unknown-model)
- ukiyo-p/aeon#43, #42 (bot-unknown-model)

Logged under `### pr-review` in `memory/logs/2026-12-25.md`.
