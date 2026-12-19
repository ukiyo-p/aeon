Now the final output, carrying the substance.

## PR Review — review mode, ukiyo-p/ukiyo (2026-12-19)

Scope: all watched repos (`memory/watched-repos.md` → `ukiyo-p/ukiyo` only; `${var}` empty). Three open PRs found, all three skipped under the skip rules — zero reviewed, zero comments posted.

| PR | Author | Head SHA | Skip reason |
|---|---|---|---|
| ukiyo-p/ukiyo#51 | macmiranda | `0d99501b` | dup-SHA — receipt-bearing review already posted at this head |
| ukiyo-p/ukiyo#50 | macmiranda | `ba76185f` | dup-SHA — receipt-bearing review already posted at this head |
| ukiyo-p/ukiyo#52 | ukiyo-runner-bot[bot] | `17f5f187` | bot-unknown-model — no `<!-- aeon-model:... -->` marker |

Skill counts for the run summary: reviewed 0, skipped 3 (drafts 0, bots 1 [same-model 0, unknown 1], dup-SHA 2, bot-reviewed-recently 0).

Notes on the two skip classes:

- **dup-SHA (2)** — Both human PRs carry six earlier reviews, the newest from `ukiyo-runner-bot[bot]` at `2026-12-19T20:29Z` on exactly the current head commit, each body containing an `<!-- aeon-review:{...} -->` receipt. `scripts/dev-loop-review.sh reviewed` still exits 1 for them because its `review_actor()` can't read `/user` under this App installation token and falls back to `github-actions[bot]`, while the actual reviewer login is `ukiyo-runner-bot[bot]`. I confirmed the receipts directly against the pulls reviews API instead — one receipt per PR at the current head — so this is a helper limitation, not an unreviewed PR. Worth a human-approved fix in the helper; out of scope here.
- **bot-unknown-model (1)** — #52 is `ukiyo-runner-bot[bot]` with no model marker. The marker requirement landed at 20:54 UTC today; #52 dates from 2026-12-15, so "unknown" is the expected read, not a skill bug. The "different-model bot PR may be reviewed" path still has no test case — #52 is the only bot PR left open (#49, #56, #58, #61, #63 have since closed or merged).

No notification sent: the skill gates notify off when every PR is skipped. Log entry appended to `memory/logs/2026-12-19.md` under `### pr-review` (mode discriminator: review).

## Summary

- Ran the REVIEW branch of `pr-review` across the single watched repo `ukiyo-p/ukiyo`.
- Listed 3 open PRs; all 3 skipped (2 dup-SHA at current head, 1 bot-unknown-model); none reviewed, no GitHub writes.
- Modified: `memory/logs/2026-12-19.md` (appended the `### pr-review` run record).
- Follow-up for the operator: `scripts/dev-loop-review.sh reviewed` mis-reports "not reviewed" under the App token because it can't resolve the reviewer login — the dev-loop gate inherits the same fallback, so it may count 0 receipts at a valid review.
