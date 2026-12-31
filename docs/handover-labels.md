---
format: OKF-1
id: handover-labels
title: PR handover labels
description: The visible-label contract every PR skill shares - the handover:* vocabulary, the nine-row precedence table, the transitions that record a decision, and the migration off hidden review annotations.
version: 1
created: 2026-12-31T17:56:55Z
updated: 2026-12-31T17:56:55Z
author: AI-generated (AEON feature skill)
generator: AEON feature skill (qwen/qwen3.8-flash)
status: proposed
human_reviewed: false
reviewer: null
review_date: null
---

# PR handover labels

Every PR-related skill (`pr-review`, `pr-rework`, `auto-merge`, and the `feature`
dev-loop handoff) decides what it may do with a pull request from the same nine
rows, read off the PR's **labels**. Nothing in the handover path writes or reads a
hidden HTML comment in a review body.

| File | Role |
|---|---|
| `scripts/handover.sh` | the label vocabulary, the decision table, and the transitions |
| `scripts/aeon-review-gate.sh` | the gate `pr-rework` and `auto-merge` call |
| `scripts/pr-review-skip.sh` | the gate `pr-review` calls |
| `scripts/dev-loop-review.sh` | posts the review, then records its decision as labels |
| `scripts/pr-review-resolve.sh` | closes inline threads that the current decision no longer blocks |

A decision is visible in the PR sidebar, the timeline and the API, so a human or
another bot can set a stop that no later automated run can argue past. That is the
whole point: an annotation inside a review body is only as strong as the login
allowlist that agrees to trust it, and only one participant could write it.

## Labels

Created on demand by the skill that sets the decision, so a repo needs no setup:

| Label | Meaning | Set by |
|---|---|---|
| `handover:review-requested` | the PR awaits a `pr-review` pass at the current head | on open, on every new head, and by `pr-rework` after a push |
| `handover:approved` | `pr-review` found no `[CRITICAL]` and no `[ISSUE]` at the labelled head | `pr-review` |
| `handover:disagreement` | **explicit veto by any participant** | anyone; only a human removes it |
| `handover:skip-draft` | deterministic skip: draft PR | `pr-review` |
| `handover:skip-external-bot` | deterministic skip: external bot author (agent identities excluded) | `pr-review` |
| `handover:skip-same-model` | deterministic skip: bot PR produced by the reviewer's own model | `pr-review` |
| `handover:skip-duplicate-sha` | deterministic skip: this head already has a decision | `pr-review` |
| `handover:head:<sha12>` | binds the decision to the exact head it was made about | every decision above |
| `handover:model:<slug>` | the model that produced this PR | the producing skill, corrected after the run |

Existing labels are reused rather than duplicated: `needs-rework` (a `[CRITICAL]`
finding, or an operator asking for a fix) and `needs-discussion` (a non-blocking
`[ISSUE]` a human should talk about).

`<slug>` is the model id normalised to label-safe characters: lowercased, every run
of characters outside `[a-z0-9._-]` collapsed to a single `-`, trimmed to 35
characters so the full label stays inside GitHub's 50-character limit.
`qwen/qwen3.8-flash` becomes `handover:model:qwen-qwen3.8-flash`.

## The decision table

Evaluate in order; **first match wins**. Labels are matched case-insensitively.
Read them alongside `head.sha`, `draft` and `user.login`. Label application
timestamps are for audit only - never for a verdict.

| # | Condition | `pr-review` | `pr-rework` | `auto-merge` | `feature` handoff |
|---|---|---|---|---|---|
| 1 | `handover:disagreement` | `review:explicit-request` if explicitly requested | `skip:disagreement` | `skip:disagreement` | `skip:disagreement` |
| 2 | `needs-rework` | `review:labeled-rework` | `rework:labeled` | `skip:needs-rework` | `skip:needs-rework` |
| 3 | `needs-discussion` | `review:explicit-request` if explicitly requested | `skip:discussion` | `skip:needs-discussion` | `skip:needs-discussion` |
| 4 | `draft` or `handover:skip-draft` | `skip:draft` | `skip:draft` | `skip:draft` | `skip:draft` |
| 5 | external bot author or `handover:skip-external-bot` | `skip:external-bot:<login>` | `skip:external-bot:<login>` | `skip:external-bot:<login>` | `skip:external-bot:<login>` |
| 6 | `handover:model:<slug>` equals the reviewer model, or `handover:skip-same-model` | `skip:bot-same-model` | `skip:bot-same-model` | `skip:bot-same-model` | `skip:bot-same-model` |
| 7 | `handover:head:<head_sha[:12]>` **and** `handover:approved` | `skip:duplicate-sha` | `skip:approve-ready` | `eligible` | `skip:approved` |
| 8 | `handover:head:<head_sha[:12]>` with any other decision | `skip:duplicate-sha` | `skip:no-current-decision` | `skip:no-current-decision` | `skip:no-current-decision` |
| 9 | no decision label at this head, or only a stale `handover:head:*` | `review:<reason>` | `skip:no-current-decision` | `skip:no-current-decision` | `skip:no-current-decision` |

`<reason>` is `human`, `bot-unknown-model` or `bot-different-model`, so a log line
says why the review happened without re-deriving the author and model labels.

Exit codes are the same everywhere: `0` act, `1` skip, `2` the state could not be
read. A consumer that gets `2` must not act - never decide blind.

Rows 1 to 3 can ask a consumer to **act** (`review:...`, `rework:...`). An ask
never overrides a structural gate: a draft is not reworked and an external bot's
PR is not touched, `needs-rework` label or not. The act token is therefore held
until rows 4 and 5 have had their say, and only returned if neither stops the PR.
A stop token from rows 1 to 3 returns immediately, so a `needs-rework` label still
outranks an `handover:approved` bound to the same head.

Row 1 precedes every other row and there is no trusted-login allowlist for
verdicts, so one participant's `handover:disagreement` is enough to stop another
run from proceeding. `needs-rework` and `needs-discussion` are participant-settable
stops too, and unlike the head-bound decisions they do not expire on a push: an
operator label means what it says until someone removes it or `pr-rework` resets it.

## Transitions

All through the label API. `scripts/handover.sh apply <owner/repo#pr> <transition> [sha]`.

1. **Row-1 reset** (`review-requested`) - on open and on every `synchronize`:
   remove `handover:approved`, `needs-rework`, `needs-discussion`, every
   `handover:head:*` and `handover:skip-duplicate-sha`; add
   `handover:review-requested`. Never remove `handover:disagreement` automatically.
2. **`pr-review` completes** - `approve-ready` adds `handover:approved` plus the
   head label and clears the review request and both stop labels;
   `discussion-needed` adds `needs-discussion` plus the head label and clears
   `handover:approved`; a `[CRITICAL]` adds `needs-rework` plus the head label and
   clears `handover:approved`.
3. **`pr-rework` pushes a fix** - row-1 reset, which is also what makes the new
   head reviewable again.
4. **Any participant adds `handover:disagreement`** - immediate freeze, regardless
   of `handover:approved` or any bot review. A human removes it when resolved.

A push needs no cleanup beyond the reset: the head label it leaves behind names the
old commit, and rows 7 and 8 only match the current one.

## Permissions

Setting labels needs the `issues: write` permission on the target repository -
`contents: write` alone is not enough, and a GitHub App must have the Issues
permission granted to the installation. A skill that cannot write labels cannot
record a decision, so it must report the failure rather than post a review and
leave the PR looking undecided.

## After 1.0 of the annotation scheme

PRs opened before this contract still carry `<!-- aeon-review:... -->` and
`<!-- aeon-model:... -->` in their bodies. Nothing reads them any more, so those
PRs look undecided until the next `pr-review` pass, which is the safe direction:
an unreviewed head is reviewed, not merged.
