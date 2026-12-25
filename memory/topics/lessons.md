# Lessons learned

Durable lessons promoted out of daily logs. MEMORY.md keeps the one-line index.

## App installation token actor resolution

GitHub App installation tokens 403 on `GET /user`. `gh` prints the error JSON on **stdout** and exits 1. Helpers that captured that body treated it as a login, so receipt filters and ledger folds matched nothing (`github-actions[bot]` fallback, or a JSON blob that is not a login).

Resolution that landed: `/user` first when readable; on 403, parse `gh auth status` with `Active account: true` winning; `valid_login` shape guard; `github-actions[bot]` only as the last fallback. Three copies (`feature-open-pr.sh`, `dev-loop-review.sh`, `state_store.sh`) were extracted into `scripts/lib/actor.sh` once #29, #30, and #33 merged (aeon #37). The proof gate (`dev-loop-proof.sh`, aeon #42) was the remaining caller.

Related, separate bug: `votes` and ledger `read` called `repos/{owner}/{repo}` (checkout) while `ensure`/`comment`/`append` honor `GH_REPO`. On a fork the checkout is not the ledger repo, so a voted thread or fold reads as empty (aeon #43, #46).

[source: logs/2026-12-23#feature]

## Large PR file lists

`gh pr view --json files` is capped. A one-pass `--jq` over `gh api repos/<owner>/<repo>/pulls/N/files --paginate` looks empty when each page is a separate JSON document. Paginate and read each page.

[source: logs/2026-12-22#feature]

## ci-tests.yml was removed on purpose

`.github/workflows/ci-tests.yml` is absent because `1e9cc64e` ("remove ci test from upstream", macmiranda, 2026-12-08) deleted it. Upstream `aeonfun/diel-cloud` still has the file. Restoring it would revert an operator decision. Lane suites that the workflow would have run are not enforced on PRs here; run them locally when a change needs them.

[source: logs/2026-12-23#feature]

## OKF certification reset

`docs/architecture/storage-resilience-core.md` (ukiyo, version 4, `human_reviewed: true`, reviewer macmiranda, `review_date: 2026-12-17`) is stale: it still calls the fault simulator and local-fs adapter follow-up work, though both merged 2026-12-19. Per `docs/OKF.md`, a substantive revision must increment `version` and reset `status: proposed`, `human_reviewed: false`, `reviewer: null`, `review_date: null`. Correcting the prose un-certifies a human-reviewed doc. Named in the contract-test PR body; not bundled.

[source: logs/2026-12-23#feature]
