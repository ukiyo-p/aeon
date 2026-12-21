⚠️ PR Rework - 2026-12-21

## PR Rework - 2026-12-21

Scanned 10 open PRs across 2 watched repos. **1 PR reworked, 1 blocked on a [CRITICAL].**

- Reworked: ukiyo-p/ukiyo#51 @ab97576 - 2 issues addressed
- Blocked: ukiyo-p/aeon#23 @8597ffa5 - 1 critical, 1 issue, fork PR (cannot push)
- Skipped: 8 (6 bot-authored, 1 already approve-ready, 1 stale receipt SHA)

### ukiyo-p/ukiyo#51 - both [ISSUE] findings fixed

`crates/storage/storage-replication/src/lib.rs` (246 insertions, 37 deletions)

- `:136` - greedy sorted target selection over-scheduled. Now each round takes the target that closes the most unmet requirements (count deficit + unrepresented failure-domain kinds), ties to the lower resource ID. One copy closes both instead of two, and the gap-closing target no longer lands in `deferred` under a concurrency limit of 1.
- `:134` - targets are now deduplicated, and a target already holding a *counting* replica is dropped from the pool, so a plan can no longer report `satisfied=true` without adding a durable location. A non-counting copy (corrupt / unavailable / failed verification) leaves the target offered, since replacing it is real work.

Verified in a throwaway clone: `cargo test --workspace` green (26 binaries, `storage_replication` 15 → 20), `cargo fmt --all --check` and `cargo clippy -- -D warnings` clean. Two of three mutations caught; the `dedup()` alone is not load-bearing (the winner is removed from the pool anyway) and the log says so.

### ukiyo-p/aeon#23 - [CRITICAL], not actionable from here

Head branch is `main` on the fork `aeonfun/diel-cloud`, `maintainerCanModify: false`, push returns HTTP 403. Both findings confirmed in the fork's `.github/workflows/diel-cloud.yml`: no `GH_APP_ID` / `GH_APP_PRIVATE_KEY` / `app-token` path (so `GH_TOKEN` falls back to `secrets.GH_GLOBAL || secrets.GITHUB_TOKEN`), and `timeout-minutes: 50` against the base repo's `120`.

Needs the fork owner to enable "Allow edits from maintainers", or a maintainer-applied patch.