---
name: auto-merge
description: Automatically merge open PRs that have passing CI, no blocking reviews, and no conflicts
metadata:
  title: Auto Merge
  category: core
  tags:
    - dev
    - meta
  var: ""
---
<!-- autoresearch: variation C - safety-hardened (author allowlist, size cap, per-PR merge-state confirmation, fork block, dry-run mode) so an autonomous agent with merge credentials cannot accidentally ship a hostile or oversized PR -->

> **${var}** - Repo (owner/repo) to target. If empty, uses every repo in memory/watched-repos.md.
> Env: `AUTO_MERGE_DRY_RUN=1` logs intent without merging. `MAX_AUTO_MERGE=N` caps merges per run (default 3).

Merge open PRs that are fully green **and** pass an explicit safety policy. The policy exists because this skill runs autonomously with write access - a bug in the gate is a bug that ships to main.

Read memory/MEMORY.md and memory/watched-repos.md for repos to target.
Read the last 2 days of memory/logs/ to avoid re-logging PRs already merged.

## Safety policy

A PR merges only when every one of the following holds:

- **Author allowlist**: `author.login` is one of `dependabot[bot]`, `renovate[bot]`, `github-actions[bot]`, OR appears under a `## Trusted Authors` section in memory/watched-repos.md. No allowlist → only the three bot logins are eligible.
- **Size cap**: `additions + deletions ≤ 500`. Override by applying the label `auto-merge-large` on the PR.
- **Base branch**: `baseRefName` is `main` or `master`. Refuse any other target.
- **Not a fork**: `isCrossRepository == false` (fork CI can be tampered with).
- **Not draft**: `isDraft == false`.
- **Not already queued**: `autoMergeRequest == null` (avoid fighting GitHub's native auto-merge if a human enabled it) and the PR is not already in a merge queue (`mergeQueueEntry == null`, checked in step 2b).
- **No opt-out label**: none of {`do-not-merge`, `wip`, `hold`, `needs-review`, `blocked`} present.
- **Mergeable state**: the confirmed `mergeStateStatus` from step 2 is `CLEAN` (this is stricter than `mergeable == "MERGEABLE"` - CLEAN additionally requires branch-protection gates to be satisfied). The value in `gh pr list` is not this gate.
- **Reviews**: `reviewDecision != "CHANGES_REQUESTED"`.
- **Handover labels**: the PR carries a `handover:head:<sha12>` label for **its current head SHA** bound to `handover:approved`. `pr-review` posts `COMMENT` reviews, so a flagged PR can still look `CLEAN` on a repo without required human approvals; the labels are what say otherwise. A `needs-rework` or `needs-discussion` label blocks the merge, and a `handover:disagreement` label from any participant blocks it unconditionally. Head labels for older SHAs are stale: a push drops them, so the PR needs a fresh decision before it can merge. A PR with no decision at the current head is not merged either - see the gate in step 3.
- **Checks**: every entry in `statusCheckRollup` has `conclusion` in `{SUCCESS, NEUTRAL, SKIPPED}`. Any `FAILURE`, `TIMED_OUT`, `CANCELLED`, `PENDING`, or `null` conclusion disqualifies the PR.
- **Retry cap**: this PR has been attempted fewer than 3 times. A PR that has hit `MERGE_FAIL` three times across runs is paused - repeated failure on a CLEAN-looking PR usually means something subtle (a required check that didn't surface, branch-protection drift, token scope drift). Surface it and stop looping.

## Steps

0. **Bootstrap state** - per-PR retry counter lives in `memory/topics/auto-merge-state.json`:
   ```bash
   mkdir -p memory/topics
   ```
   Then check for `memory/topics/auto-merge-state.json` with Glob; if it is missing, create it with the Write tool holding `{"prs":{},"last_run":null}` (a `[ -f ] ||` test and an `echo ... > file` redirect are both refused in this run).
   Schema:
   ```json
   {
     "last_run": "2026-05-23T08:00:00Z",
     "prs": {
       "owner/repo#123": {
         "first_seen": "2026-05-21T10:00:00Z",
         "last_attempt": "2026-05-23T08:00:00Z",
         "attempts": 2,
         "last_outcome": "merge_failed",
         "last_error": "Pull Request is in unstable state"
       }
     }
   }
   ```
   PR keys are `<owner>/<repo>#<number>` so state survives multi-repo runs. Cap to 50 most-recent entries (LRU by `last_attempt`). Validate with `jq empty` after write; restore from `.bak` on failure.

1. **List open PRs** for each watched repo with the field set used by the other gates. Do not request `mergeStateStatus` here:
   ```bash
   gh pr list -R owner/repo --state open --json number,title,author,isDraft,mergeable,reviewDecision,statusCheckRollup,autoMergeRequest,isCrossRepository,labels,additions,deletions,baseRefName
   ```

2. **Confirm merge state per PR.** `gh pr list --json mergeStateStatus` and a repository-wide GraphQL `pullRequests { mergeStateStatus }` query can both report `BLOCKED` for a PR whose per-PR lookup is `CLEAN`. Do not skip or merge from either bulk value, and do not re-implement the lookup. For every open PR, run:
   ```bash
   ./scripts/auto-merge-state.sh owner/repo NUMBER
   ```
   stdout is the confirmed `mergeStateStatus`. Exit `0` means `CLEAN` and this gate passes. Exit `1` means a definite status other than `CLEAN`: skip as `SKIP:mergeStateStatus=<status>` using the printed status. Exit `2` means the lookup failed or stayed `UNKNOWN` after one retry: skip as `SKIP:mergeStateStatus=UNKNOWN-persistent` and let the next run retry. A confirmed `BLOCKED` is only that status. Do not describe it as awaiting CODEOWNER review unless a ruleset read in this run actually sets `require_code_owner_review`.

   2b. **Skip PRs already in a merge queue.** A PR this skill queued on an earlier run is still open, so it would be merged again, bump `attempts`, and hit the retry cap while it waits. `gh pr list` does not expose the queue, so ask GraphQL per PR:
   ```bash
   gh api graphql -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){mergeQueueEntry{state}}}}' \
     -f o=owner -f r=repo -F n=NUMBER --jq '.data.repository.pullRequest.mergeQueueEntry.state // ""'
   ```
   A non-empty state (e.g. `QUEUED`, `AWAITING_CHECKS`, `MERGEABLE`) skips the PR as `SKIP:already-queued:<state>`. A failed lookup skips it as `SKIP:merge-queue-unknown`. Neither counts as an attempt: do not touch its `attempts`, and leave its state entry as is.

3. **Apply the safety policy** to each PR. Record a verdict for every PR: either `MERGE` or `SKIP:<specific-reason>`. Reasons must name the failing gate - e.g. `SKIP:author-not-allowlisted:contributor123`, `SKIP:size-cap:823-lines`, `SKIP:mergeStateStatus=BEHIND`, `SKIP:label:do-not-merge`, `SKIP:check-failed:lint`, `SKIP:retry-cap:3-attempts`, `SKIP:handover:needs-rework`, `SKIP:handover:needs-discussion`, `SKIP:handover:disagreement`, `SKIP:handover:no-current-decision`. Vague reasons like `SKIP:not-ready` are not acceptable. The merge-state reason uses the status printed by step 2.

   After the other gates, check the PR's handover labels. Do not re-implement the table:
   ```bash
   ./scripts/aeon-review-gate.sh auto-merge-pr owner/repo#NUMBER
   ```
   stdout is `eligible` or `skip:<reason>`. Exit `0` → this gate passes; exit `1` → skip as `SKIP:handover:<reason>`; exit `2` → skip as `SKIP:handover-unavailable` and let the next run retry. A `needs-rework` or `needs-discussion` label must skip even when `reviewDecision` is empty and `mergeStateStatus` is `CLEAN`, and so must a `handover:disagreement` label from any participant - that one cannot be talked past by a later approval.

4. **Merge qualifying PRs**, up to MAX_AUTO_MERGE (default 3):
   - If `AUTO_MERGE_DRY_RUN=1`, log `DRY_RUN:would-merge #N` and continue - **do NOT** invoke merge.
   - Otherwise:
     ```bash
     gh pr merge NUMBER -R owner/repo --squash --delete-branch
     ```
     A zero exit is not proof of a merge: on a repo with a merge queue, `gh pr merge` exits 0 after only adding the PR to the queue. Confirm with GitHub before counting or reporting it:
     ```bash
     gh pr view NUMBER -R owner/repo --json state,mergeCommit --jq '[.state, (.mergeCommit.oid // "")] | @tsv'
     ```
     Only `MERGED` with a commit SHA is a merge: report that SHA, never one inferred from the command output. `OPEN` means it was queued: log `QUEUED #N`, record `last_outcome: queued`, and report it as queued, not merged. The pull request stays open while the merge queue holds it, waiting to merge into the base branch. Any other result, or a failed lookup, is logged as `MERGE_UNCONFIRMED #N` and reported as such. `MERGED` and `QUEUED` both count toward `MAX_AUTO_MERGE`: a merge was attempted and GitHub accepted the command, so the cap still bounds how much this run can send to `main`. A confirmed `QUEUED` outcome is notified in step 5. `MERGE_UNCONFIRMED` is not.
     Increment `state.prs["<owner>/<repo>#<N>"].attempts` on every attempt regardless of outcome. Set `first_seen` if absent. Reset to 0 (delete the entry) for PRs that no longer appear in the open list (already merged or closed since the last run).
     If the merge fails (non-zero exit), capture stderr and log `MERGE_FAIL #N: <stderr>`. Record `last_outcome: merge_failed` and `last_error: <stderr ≤200 chars>` on the state entry. A failed merge does NOT count toward the per-run `MAX_AUTO_MERGE` cap - continue to the next qualifying PR. A PR whose `attempts` has reached 3 is filtered out in step 3 with `SKIP:retry-cap:3-attempts`; surface it in step 5b instead of retrying.

5. **Send a notification** via `./notify` when at least one real (non-dry-run) merge succeeded, **or** at least one PR was confirmed `QUEUED`, **or** at least one PR has hit the retry cap (5b below). A dry run sends no notification. No merges, no queued PRs, and no cap hits → no notification, just a log entry. Put every section that fired into one message. A queued PR is not a merge: do not report a merge SHA for it, and do not say the queue is cleared.

   5a. **At least one merge succeeded:**
   ```
   **Auto Merge - ${today}**
   Merged N PR(s) on owner/repo:
   - #123: PR title (+45/-12, by @author) - squash merged abc1234   (the mergeCommit SHA GitHub returned)
   Queue cleared. Self-improve cycle unblocked.
   ```

   5c. **At least one PR was confirmed `QUEUED`:**
   ```
   **Auto Merge - ${today}**
   Queued N PR(s) on owner/repo:
   - #123: PR title (+45/-12, by @author) - queued for main; still open, waiting to merge into the base branch
   ```
   Use the PR's actual `baseRefName`. Do not describe a queued PR as merged or closed.

   5b. **Retry cap reached on ≥1 PR** (`AUTO_MERGE_RETRY_CAP`) - include in the same message if it fires with 5a or 5c, otherwise stand-alone:
   ```
   **Auto Merge - retry cap**
   Hit retry cap (3 attempts) on:
   - owner/repo#40 - last error: "Pull Request is in unstable state"
   Stopping auto-merge attempts on this PR. Investigate manually.
   ```
   Dedup: suppress re-notify if the *exact same* set of cap-hit PR keys already notified within the last 24h (grep `memory/logs/` for prior `AUTO_MERGE_RETRY_CAP` entries).

6. **Persist state** - write the updated `memory/topics/auto-merge-state.json`. Update `last_run` to current timestamp. Validate with `jq empty`; on failure restore from a `.bak` written before this run.

7. **Log through the one writer** - write the bullets below to a scratch file and run `bash scripts/skill-log.sh append --skill auto-merge --mode write --body-file <file>`, which supplies the `### auto-merge` heading and the `- time:` / `- run:` / `- mode:` / `- status:` envelope. Never append to `memory/logs/${today}.md` yourself:
   - `Mode`: live | dry-run
   - `Repo(s)`: list
   - `Merged`: `#N title @author +A-D SHA` per line, confirmed `MERGED` by GitHub
   - `Queued`: `#N` per line (merge queue accepted it; not merged yet)
   - `Skipped`: `#N SKIP:<reason>` per line
   - `Retry-capped`: `owner/repo#N - <last_error>` per line (empty if none)
   - `Totals`: `merged=X queued=Q qualified=Y considered=Z retry_capped=R`
   - If zero qualified, include a verdict breakdown: `AUTO_MERGE_SKIP: 0/Z qualifying (behind=B blocked=L failing=F draft=D already-queued=U author-blocked=A size-blocked=S retry-capped=R review-blocked=V)`

## Network note

`gh` authenticates via the workflow's GITHUB_TOKEN - no curl needed. If `gh pr merge` fails with `Resource not accessible by integration`, the workflow token lacks merge permission on that repo; log once and notify at most once per 7 days (check memory/logs/ for prior notification) to avoid alert spam.

## Constraints

- Never decide `mergeStateStatus` from `gh pr list` or a repository-wide pull request query. Confirm each PR with `./scripts/auto-merge-state.sh`.
- Never merge a PR whose author is not allowlisted, even if every other gate is green.
- Never merge a PR whose current head has no `handover:approved` decision bound to it, or that carries `needs-rework`, `needs-discussion` or `handover:disagreement`, even if `reviewDecision` is not `CHANGES_REQUESTED` and `mergeStateStatus` is `CLEAN`.
- Never bypass the size cap without the explicit `auto-merge-large` label (set by a human, not a bot).
- Never auto-retry a `MERGE_FAIL` within the same run - if the first merge attempt fails, log and move on.
- After 3 failed attempts across runs, stop retrying that PR. Surface it once via the retry-cap notification and let the operator investigate.
- Do not modify PR state other than merging (no comments, no label edits, no branch updates).

## Running this as an agent-shipping loop

To close the loop on PRs the agent itself opens (from `feature`, `external-feature`, `self-improve`, etc.), add the agent's GitHub identity under a `## Trusted Authors` section in `memory/watched-repos.md`:

```markdown
## Trusted Authors
- diel-cloud-bot
- claude-code[bot]
```

Once allowlisted, agent PRs flow through the same safety policy as bot PRs and get auto-merged on green CI. The retry cap protects against runaway behavior on a stuck PR.
