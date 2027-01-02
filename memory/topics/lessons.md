# Lessons learned

Durable lessons promoted out of daily logs. MEMORY.md keeps the one-line index.

## App installation token actor resolution

GitHub App installation tokens 403 on `GET /user`. `gh` prints the error JSON on **stdout** and exits 1. Helpers that captured that body treated it as a login, so receipt filters and ledger folds matched nothing (`github-actions[bot]` fallback, or a JSON blob that is not a login).

Resolution that landed: `/user` first when readable; on 403, parse `gh auth status` with `Active account: true` winning; `valid_login` shape guard; `github-actions[bot]` only as the last fallback. Three copies (`feature-open-pr.sh`, `dev-loop-review.sh`, `state_store.sh`) were extracted into `scripts/lib/actor.sh` once #29, #30, and #33 merged (aeon #37). The proof gate (`dev-loop-proof.sh`, aeon #42) was the remaining caller.

Related, separate bug: `votes` and ledger `read` called `repos/{owner}/{repo}` (checkout) while `ensure`/`comment`/`append` honor `GH_REPO`. On a fork the checkout is not the ledger repo, so a voted thread or fold reads as empty (aeon #43, #46).

Related, login-variant bug (RESOLVED): review-thread comments posted by the reviewer return GraphQL `author.login` = `ukiyo-runner` (no `-bot[bot]` suffix), so `scripts/pr-review-resolve.sh`'s `trusted` list only matched `ukiyo-runner-bot[bot]` / `ukiyo-runner-bot` / `github-actions[bot]` / `aeonframework` and the bot's own `[ISSUE]` threads stayed open (seen on aeon #170: 2 stale threads left open). Fixed by aeon #171 (merged 2027-01-02), which adds `ukiyo-runner` and `ukiyo-runner[bot]` to `trusted` with a regression test.

[source: logs/2027-01-02#pr-review]

[source: logs/2026-12-23#feature]

## Large PR file lists

`gh pr view --json files` is capped. A one-pass `--jq` over `gh api repos/<owner>/<repo>/pulls/N/files --paginate` looks empty when each page is a separate JSON document. Paginate and read each page.

[source: logs/2026-12-22#feature]

## ci-tests.yml: deleted, then operator-restored

`.github/workflows/ci-tests.yml` was deleted by `1e9cc64e` ("remove ci test from upstream", macmiranda, 2026-12-08); upstream `aeonfun/diel-cloud` still had the file, and the lane suites under `scripts/tests/ci-lanes.txt` went unenforced on PRs for a period. By 2026-12-31 the operator had restored `ci-tests.yml` on main, and it now runs the lanes and triggers on `memory/logs/**` and `output/.chains/**` (#125). Earlier entries saying the lanes are not enforced here are superseded; run `bash scripts/tests/run_ci_lane.sh --check` locally when a change needs it.

[source: logs/2026-12-31#pr-review]

## OKF certification reset

`docs/architecture/storage-resilience-core.md` (ukiyo, version 4, `human_reviewed: true`, reviewer macmiranda, `review_date: 2026-12-17`) is stale: it still calls the fault simulator and local-fs adapter follow-up work, though both merged 2026-12-19. Per `docs/OKF.md`, a substantive revision must increment `version` and reset `status: proposed`, `human_reviewed: false`, `reviewer: null`, `review_date: null`. Correcting the prose un-certifies a human-reviewed doc. Named in the contract-test PR body; not bundled.

[source: logs/2026-12-23#feature]

## Merge state: use auto-merge-state.sh, not gh pr list

`gh pr list`'s `mergeStateStatus` can report `BLOCKED` while the PR is actually `CLEAN` (2026-12-30: ukiyo PRs #114 and #115 read `BLOCKED` via `gh pr list` but `./scripts/auto-merge-state.sh ukiyo-p/ukiyo 115` printed `CLEAN`). The auto-merge skill forbids deciding merge state from `gh pr list`; read `./scripts/auto-merge-state.sh` (GraphQL merge state and `mergeQueueEntry`) instead.

[source: logs/2026-12-30#feature]

## Fresh-clone git auth and identity

`gh repo clone` / `gh pr checkout` into a fresh clone do not carry the workspace's git identity or credential helper: the first commit fails with "Author identity unknown" and the first push hangs on a `Username for 'https://github.com'` prompt until the 180 s timeout. Run `gh auth setup-git` once, set clone-local `user.name`/`user.email` (match the repo's bot author), and push with `GIT_TERMINAL_PROMPT=0` so a remaining gap fails fast. Added to the feature and pr-rework skills by aeon #116.

[source: logs/2026-12-31#self-improve]

## Runner service availability

Before ruling work out as "no service in this runner": PostgreSQL 16 binaries are at `/usr/lib/postgresql/16/bin` (`initdb`, `pg_ctl`, `postgres`) and `docker`/`podman` exist, so live-DB acceptance criteria are verifiable (the 2026-12-30 catalog-persistence PR #114 was built and tested that way after four runs had skipped #94 on the false premise that no PostgreSQL existed).

[source: logs/2026-12-30#feature]

## Rust toolchain is not preinstalled

The runner has no `cargo` on PATH by default but does have rustup. Run `rustup toolchain install stable --profile minimal --component rustfmt --component clippy` before Rust work, or the first `cargo` call fails with "rustup could not choose a version of cargo to run".

[source: logs/2026-12-31#feature]
