ℹ️ PR Review - 2026-12-25

**PR Review - 2026-12-25**

Reviewed 2, skipped 6 (drafts: 0, bots: 0 [same-model 0], dup-SHA: 6, bot-reviewed-recently: 0).

- ukiyo-p/ukiyo#80: blocked - 1 critical, 0 issues (new PR; encoder now rejects any `%` field)
- ukiyo-p/ukiyo#79: approve-ready - 0 critical, 0 issues (rework, new head SHA)

#80 adds a `value.contains('%')` guard that main does not have: `main` writes `%25` and `decode_field` still decodes it, so a checkpoint like `disk 95% full` can no longer be journaled. The PR's comment calling `%25` a dead escape is false.