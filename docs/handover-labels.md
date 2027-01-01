---
format: OKF-1
id: handover-labels
title: PR handover contract
description: The contract every PR skill shares - native review gates, one commit and model label per skill namespace, the precedence table, and the migration off hidden review annotations.
version: 1
created: 2026-12-31T17:56:55Z
updated: 2026-12-31T17:56:55Z
author: AI-generated (AEON feature skill)
generator: AEON feature skill (qwen/qwen3.8-flash)
status: accepted
human_reviewed: true
reviewer: macmiranda
review_date: 2027-01-01
---

# PR handover contract

`pr-review`, `pr-rework`, `auto-merge` and the `feature` handoff decide what to do
with a pull request from one precedence table in `scripts/handover.sh`. Nothing in
the handover path writes or reads a hidden HTML comment in a review body.

## Native gates

Approval and disagreement are GitHub state, not labels.

- **Approved** means an `APPROVED` review whose `commit_id` is the current head.
  A push invalidates it. Only a user with write access (`OWNER`, `MEMBER`,
  `COLLABORATOR`) or an agent identity can approve, so a passing account on a
  public repo cannot make a PR mergeable.
- **Blocked** means `CHANGES_REQUESTED` at the current head from anyone, or any
  unresolved review thread. Each reviewer's latest non-comment review counts.

## Labels

No label names a commit. The head `pr-review` has reviewed is the `commit_id` of
a review that carries a `**Verdict**` line and comes from an agent identity or an
account with write access. Labels record only the model each skill last ran with:

| Namespace | Label |
|---|---|
| `pr-review` | `pr-review:model:<slug>` |
| `pr-rework` | `pr-rework:model:<slug>` |
| `feature` | `feature:model:<slug>` |

`scripts/handover.sh record <owner/repo#pr> <namespace> <model>` replaces the
namespace's label and creates it on demand. The label list grows only with new
models.

`<slug>` is the model id lowercased, with
characters outside `[a-z0-9._-]` collapsed to `-`. A slug that would exceed
GitHub's 50-character label limit is truncated and given a short hash.

Participant labels say what a PR needs or what to leave alone. They do not expire
on a push.

| Label | Meaning | Old names still accepted |
|---|---|---|
| `need:rework` | a fix is wanted | `needs-rework` |
| `need:discussion` | a human has to talk first | `needs-discussion` |
| `need:review` | do not merge before a human review | `needs-review` |
| `skip:review` | `pr-review` leaves it alone | `no-review` |
| `skip:merge` | neither reviewed nor merged by automation | `do-not-merge`, `wip`, `hold`, `blocked` |

## Precedence

First match wins.

| # | Condition | `pr-review` | `pr-rework` | `auto-merge` / `feature` |
|---|---|---|---|---|
| 1 | changes requested at head, or an unresolved thread | `review:explicit-request` if requested, else continue | `rework:blocked` | `skip:blocked` |
| 2 | `need:rework` | continue | `rework:labeled` | `skip:needs-rework` |
| 3 | `need:discussion` | continue | `skip:discussion` | `skip:needs-discussion` |
| 4 | draft | `skip:draft` | `skip:draft` | `skip:draft` |
| 5 | external bot author | `skip:external-bot:<login>` | `skip:external-bot:<login>` | `skip:external-bot:<login>` |
| 6 | bot PR written by this run's model | `skip:bot-same-model` | - | - |
| 7 | head reviewed by `pr-review` | `skip:duplicate-sha` | `skip:approve-ready` if approved | `eligible` if approved, else `skip:not-approved` |
| 8 | otherwise | `review:<reason>` | `skip:no-current-decision` | `skip:no-current-decision` |

An act token from rows 1 and 2 is held until rows 4 and 5 have had their say: a
draft or an external bot's PR is never reworked.

Notes on the rows:

- `pr-review` falls through rows 1 to 3. It is the only skill that can decide a
  new head, so stopping it there would leave a fixed PR blocked for good.
- `need:discussion` beats rows 1 and 2 for `pr-rework`.
- **Claimed fixes.** `pr-rework` replies `**Rework**: fixed in <sha>` on each
  thread it fixed. `pr-review` checks the claim, and `pr-review-resolve.sh`
  closes the thread, whoever opened it, once a later review approves that head.
  A reply from anyone after the claim keeps the thread open.
- **Same model** compares `feature:model` and `pr-rework:model`, the skills that
  write code, with the reviewer model. `pr-review:model` does not count, or a push
  could not be re-reviewed by the model that reviewed it last.
- `pr-rework` answers `skip:awaiting-review` when threads are unresolved but the
  head has no `pr-review` review yet, so it does not rework its own push before
  anyone has looked. A change request or `need:rework` still asks for work.

Exit codes: `0` act, `1` skip, `2` the state could not be read. A consumer that
gets `2` must not act.

## Review events

`dev-loop-review.sh submit` posts `approve-ready` as `APPROVE`, `blocked` as
`REQUEST_CHANGES` and `discussion-needed` as `COMMENT` with inline threads.

GitHub does not let an account approve or request changes on its own PR, and can
forbid the Actions token from approving. The review is then posted as `COMMENT`,
and a blocked one also gets `need:rework`. The `main` ruleset does not require an
approval from the agent, so its `approve-ready` comment review on its own PR, at
the current head, counts as approved. On anyone else's PR a comment never does.
Only the review's first `**Verdict**` line is read, since a later one can be
quoted text.

## Permissions

Posting reviews needs `pull-requests: write`; labels need `issues: write`.

## Interim: old receipts

Until the migration is finished, old annotations are still **read**. Nothing
writes them.

- `<!-- aeon-review:{...} -->` in an agent identity's review, for this PR and head,
  marks the head reviewed. `approve-ready` counts as approved; `blocked` and
  `discussion-needed` count as changes requested.
- `<!-- aeon-model:X -->` in a PR body names the authoring model when there is no
  `feature:model` or `pr-rework:model` label.
