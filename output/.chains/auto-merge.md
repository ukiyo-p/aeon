## Auto Merge — 2026-12-26 (live)

Mode: live. Repos: ukiyo-p/ukiyo, ukiyo-p/aeon. Considered 3 open PRs (aeon has none).

**Queued (not merged):**
- `ukiyo-p/ukiyo#77` — feat(replication): commit a copy only after its read-back matches @app/ukiyo-runner-bot +354-3

**Skipped:**
- `ukiyo-p/ukiyo#80` — SKIP:mergeStateStatus=BLOCKED
- `ukiyo-p/ukiyo#79` — SKIP:mergeStateStatus=BLOCKED

**Retry-capped:** none.

Totals: merged=0 queued=1 qualified=1 considered=3 retry_capped=0.

### What happened with #77

It passed every gate: allowlisted author (`app/ukiyo-runner-bot`), 357 changed lines (≤ 500), base `main`, not a fork, not a draft, no opt-out label (the `needs-rework` label was removed by an earlier pr-rework run), `mergeStateStatus=CLEAN`, the sole check `test` SUCCESS, no `autoMergeRequest`, an empty `mergeQueueEntry`, and `scripts/aeon-review-gate.sh auto-merge-pr ukiyo-p/ukiyo#77` returned `MERGE` at head `6839e8b`.

I ran `gh pr merge 77 --squash` (no `--delete-branch` — both watched repos use a merge queue, which refuses that flag). It exited 0, but a follow-up `gh pr view --json state,mergeCommit` returned `OPEN` with no commit, and GraphQL showed `mergeQueueEntry: {state: QUEUED}`. Per the skill's confirmation rule, that is reported as queued, not merged — no SHA is claimed. The attempt used the single `MAX_AUTO_MERGE` slot, which is why nothing else was attempted; #79 and #80 are BLOCKED regardless.

No notification was sent: zero confirmed merges and zero retry-cap hits, so the skill's notify condition was not met.

Files changed: `memory/topics/auto-merge-state.json` (reset to a single entry — `ukiyo-p/ukiyo#77`, attempts 1, `last_outcome: queued` — the #43/#46 entries are gone since both merged and no longer appear open; validated with `jq empty`), and `memory/logs/2026-12-26.md` (new `### auto-merge` section).

One thing to flag: the merge queue is what turned a qualified merge into a queue entry, so #77 will surface again next run as `SKIP:already-queued` while it sits in the queue — that path deliberately leaves the attempts counter untouched.
