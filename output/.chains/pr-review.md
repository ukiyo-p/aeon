## PR Review — ukiyo-p/ukiyo — 2026-12-19

**Mode:** review (per-PR deep review) · scope: every watched repo (`memory/watched-repos.md` → `ukiyo-p/ukiyo`, the only entry)
**Result:** 0 reviewed, 5 skipped. Notification gated off (every PR skipped).

### Skips

| PR | Head SHA | Skip reason |
|----|----------|-------------|
| ukiyo-p/ukiyo#49 | `12e92cac` | dup-SHA — receipt-bearing review already at this head |
| ukiyo-p/ukiyo#50 | `ba76185f` | dup-SHA — receipt-bearing review already at this head |
| ukiyo-p/ukiyo#51 | `0d99501b` | dup-SHA — receipt-bearing review already at this head |
| ukiyo-p/ukiyo#63 | `d74e02b9` | bot-unknown-model (`ukiyo-runner-bot[bot]`, no marker) |
| ukiyo-p/ukiyo#52 | `17f5f187` | bot-unknown-model (`ukiyo-runner-bot[bot]`, no marker) |

No draft, no WIP title, no blocking label, and no bot reviewer posted in the last 30 min.

### Two things worth a human look

**1. The dedup helper cannot see this account's own receipts.** `./scripts/dev-loop-review.sh reviewed ukiyo-p/ukiyo#49|50|51 <head>` returned exit 1 ("not yet reviewed") for all three, which would have sent this run into three duplicate reviews. GitHub shows the opposite: each PR carries one receipt at its exact current head, submitted `2026-12-19T20:29Z` by today's earlier pr-review. The cause is `review_actor()` in `scripts/dev-loop-review.sh:84` — it can't read `/user` under this App installation token (HTTP 403) and falls back to `github-actions[bot]`, but `gh auth status` shows the token acts as `ukiyo-runner-bot[bot]`, and that is the login on every review. I resolved the dedup against the reviews API directly and did not change the helper. Worth noting the same `review_actor()` feeds `submit_review`'s guard and the chain's `verify`, so the gate would count 0 receipts on a valid review.

**2. The `aeon-model` marker isn't on any bot PR — but that is timing, not a bug.** #63 was opened at 20:35Z, and the marker requirement landed in f409f1f at 20:54Z; #52 predates it by days. `scripts/run-skill.sh:40` exports `AEON_MODEL` from here on, so the next feature PR should carry it. If one created after 20:54Z still lacks the marker, that is a real skill bug.

### What this means for the queue

All five open PRs are in a clean state that just doesn't need a fresh review this run: #49 and #50 are approve-ready at their current heads, #51 has one open ISSUE at its current head, and #63/#52 are unreviewable until the marker convention takes effect. #63 is the only PR with no review at all — it needs either a `aeon-model` marker or a human, and it is 1139 lines, over the auto-merge cap.

Logged to `memory/logs/2026-12-19.md` under `### pr-review` (both notes above recorded there). No notification sent; no files changed outside the log.

## Summary

- Branch: REVIEW (default), scope: all watched repos → `ukiyo-p/ukiyo`
- Reviewed: none. Skipped: 5 (3 dup-SHA, 2 bot-unknown-model)
- Files modified: `memory/logs/2026-12-19.md` (appended `### pr-review` block)
- Follow-up: `scripts/dev-loop-review.sh` actor fallback needs a fix that works in App mode (every existing note in `feature` about `feature-open-pr.sh` is the same root cause); re-check whether the next `feature` PR carries `<!-- aeon-model:... -->`
- Exit: `PR_REVIEW_OK`
