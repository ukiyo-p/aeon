# PR Rework — 2026-12-22

Fleet mode (`${var}` empty, both watched repos). 13 open PRs scanned: 7 in `ukiyo-p/ukiyo`, 6 in `ukiyo-p/aeon`. **0 PRs reworked, 12 skipped, 1 blocked.**

## Receipt check, per PR

I parsed every `<!-- aeon-review:{...} -->` marker on every review and compared its `sha` to the PR's live `.head.sha`, rather than reusing `pr-review`'s skip list.

| PR | Head | Latest receipt | At head? |
|---|---|---|---|
| ukiyo#69 | 48d61ee7 | approve-ready@48d61ee7 | yes — skip (bot author, approved) |
| ukiyo#67 | c361aa3b | approve-ready@c361aa3b | yes — skip (bot author) |
| ukiyo#66 | 62a5be3f | discussion-needed@62a5be3f | yes — skip (bot author) |
| ukiyo#65 | 750e6f4a | none (0 reviews) | — skip (bot author) |
| ukiyo#52 | 17f5f187 | approve-ready@a77acc22 | no (stale) — skip (bot author) |
| ukiyo#51 | ab97576d | approve-ready@ab97576d | yes — skip (already approved) |
| ukiyo#50 | ba76185f | approve-ready@ba76185f | yes — skip (already approved) |
| aeon#29 | 8bad2251 | approve-ready@8bad2251 | yes — skip (bot author) |
| aeon#28 | 081acba8 | none (9 reviews, no receipt) | — skip (bot author) |
| **aeon#23** | **8597ffa5** | **blocked@8597ffa5** | **yes — qualifies** |
| aeon#22 / #21 / #19 | — | none (0 reviews) | — skip (bot author) |

Skipped breakdown: 10 bot-authored, 2 already approve-ready at head. No stale-SHA skips on human PRs.

## The one qualifying PR cannot be reworked

`ukiyo-p/aeon#23` @8597ffa5 — receipt `blocked`, 1 critical + 1 issue. It satisfies every step-1 rule but its head branch is `main` on **aeonfun/diel-cloud**, a non-fork public repo owned by `aeonfun` (not this account), with `maintainer_can_modify: false`.

I re-tested the push rather than inheriting yesterday's conclusion: cloned the fork at `8597ffa5`, ran `gh auth setup-git`, then `git push --dry-run origin HEAD:refs/heads/main` → `remote: Permission to aeonfun/diel-cloud.git denied to ukiyo-runner-bot[bot]` / HTTP 403. `gh api repos/aeonfun/diel-cloud` reports `permissions.push: false`. The block is the fork's permission, not the token scope. Clone removed; the run checkout was never touched.

Both findings re-verified against the fork's tree, unchanged since yesterday:
- **[CRITICAL]** `.github/workflows/diel-cloud.yml:954-955` binds `GITHUB_TOKEN`/`GH_TOKEN` to `secrets.GH_GLOBAL || secrets.GITHUB_TOKEN`; the file contains zero occurrences of `GH_APP_ID`, `GH_APP_PRIVATE_KEY`, `create-github-app-token` or `app-token`. The base repo's `aeon.yml:196-213` is where the App-token mint path lives.
- **[ISSUE]** `.github/workflows/diel-cloud.yml:188` sets `timeout-minutes: 50` against `aeon.yml:185`'s `120`.

This needs a human: the fork owner enabling "Allow edits from maintainers", or a maintainer-applied patch. Opening a new branch on `ukiyo-p/aeon` with those fixes would be an auth-boundary decision this skill isn't authorized to make (and #23 would remain blocked regardless).

## Summary

- No pushes, no commits — nothing was reworkable this run.
- Log written: `memory/logs/2026-12-22.md` (new file, `### pr-rework` entry with the per-PR table and both re-verified findings).
- No notification: no PRs reworked and no new critical — the aeon#23 blocked critical was already reported by yesterday's run and is unchanged (same head, same single review, no new commits), so it's suppressed as a duplicate under the 3-day dedup rule. Tell me if you'd rather I re-ping daily for a blocked critical.
- Second consecutive day this critical sits unaddressed behind a fork permission. If it stays blocked, the durable fix is a `pr-rework` rule for fork-headed PRs (e.g. propose a patch branch on the base repo, or a PR comment outlining the diff) — a change to the skill, which needs your approval.
