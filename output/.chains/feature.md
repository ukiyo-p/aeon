⚠️ ukiyo: ADR-0007 media work placement - plus a missing review gate

# Feature Built - 2026-12-30 - ukiyo-p/ukiyo

## ADR-0007: where media work runs when the server cannot decrypt

Ukiyo encrypts every photo and video on the device, so the server is never allowed to see the picture inside. But the app needs thumbnails, previews and search, and all three normally mean *looking at the content*. Until now nobody had written down who is allowed to do that work. This decision record settles it: the phone does it, at upload time, and the server never gets a copy of the decoded media or the keys.

**Why this matters:**

Six runs today passed this issue by, on the reading that it required a human to approve a decision before any agent could write it down. That reading was wrong - the issue's own Scope line says "This issue produces the decision, not the implementation" - and it has been stalling three other issues (#20 search, #73 web client, #84 mobile client) that each need this boundary before choosing how to build. The ADR does not invent a boundary: it draws the consequences of rules already accepted in PRD Security, ADR-0004 and `metadata-exposure.md`, which states the server "never needs plaintext, not even to verify a replica".

**What was built:**

- `docs/decisions/ADR-0007-media-worker-placement.md` (new): one placement for each of the five responsibilities #92 named - derivative generation, content-derived versus metadata-only indexing, format validation, integrity checking, and where derivative ciphertext lives and which key wraps it - plus rejected alternatives, real costs, and an explicit list of what stays undecided.
- `services/media-worker/README.md`: stops advertising "Media processing scaffold" and points at the ADR instead. Bumped to version 2 per OKF producer rules.
- Nothing else. No code, no certified architecture document edited (#92 bars that, because the edit resets `human_reviewed` - the ADR *names* the table row it needs and leaves that edit to you).

**How it works:**

The load-bearing line is "server-side components never obtain plaintext or key material; no exception adopted", which makes anything that decodes bytes client-side work. Previews, thumbnails, transcodes and content-derived indexes are produced by the uploading device; a metadata-only index may live server-side but is bounded strictly to what `metadata-exposure.md` already records as visible; integrity checking stays the ciphertext-only `BlobBackend::verify` path from ADR-0003. A derivative is then just an ordinary encrypted blob with its own per-object DEK, wrapped under **the same album epoch key as its source object** - which is where the one genuinely new consequence comes in: a member removed at epoch N automatically cannot get derivatives of anything added after N, so there is no separate derivative access list to keep in sync.

Costs are written down, not buried: an upload with no derivatives stays that way until a key-holding client does the work; a server that cannot see a thumbnail cannot lay out a grid, so the web and mobile clients pay a fetch-and-decrypt per page; transcoding lands on the phone; and every derivative is a new blob whose size is visible to providers and correlates with its source.

**Verification:** docs-only diff (+94/-5). The OKF producer validation ran locally and then in CI (`validate` pass, `test` success). `Closes #92` checked against GitHub - #92 is a real open issue.

## A problem found while opening it: there is no enforced human-approval gate on ukiyo

The premise this skill has relied on all day - that bot PRs sit blocked until you review them - is not configured on the repo. The active ruleset (id 28335391, `no direct push`) sets `require_code_owner_review: false`, `required_approving_review_count: 0`, `required_reviewers: []`. `.github/CODEOWNERS` says "All changes require approval from the repository owner", and `docs/OKF.md` says certification "does not substitute for required PR review protections" - but there are no required PR review protections to substitute for.

Two concrete corrections:

- `scripts/auto-merge-state.sh` reports **CLEAN** for both #115 and #114. `gh pr list` reports **BLOCKED** for both, which is precisely why the auto-merge skill forbids reading merge state from `gh pr list` - and today's earlier feature and prd-issues entries used it, recording "8 open bot PRs all awaiting CODEOWNER review" as the reason the queue is review-bound.
- The only thing actually stopping `auto-merge` is the 500-line size cap. Nine of the ten open bot PRs are 1218-4337 lines, so they are skipped. This PR is 99 lines, `ukiyo-runner-bot[bot]` is listed under `## Trusted Authors`, and CI is green - so an unattended Saturday run could have squash-merged an AI-written architecture decision into `main` with nobody reading it.

**What I did about it:** I applied the `do-not-merge` label to #115 so auto-merge skips it, and said so in the PR body. Remove that label together with an approving review, not before.

**What I did not do:** change branch protection or the trust list. Both are yours to decide - either turn on `require_code_owner_review` for the default branch, or drop the runner bot from `## Trusted Authors` in `memory/watched-repos.md`.

**What's next:** #18's album/vault naming question is still an open decision in `metadata-exposure.md`, so it stays unbuilt; ADR-0007 was written so either answer remains compatible with it. Otherwise ukiyo's board is empty for autonomous work: every remaining candidate is covered by an open PR, already satisfied on `main`, or genuinely human-gated.

PR: https://github.com/ukiyo-p/ukiyo/pull/115

ukiyo-p/aeon was skipped - its only eligible open issue (#90) is still covered by PR #100, shipped earlier today. No notification for that repo.