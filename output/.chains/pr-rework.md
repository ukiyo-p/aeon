ℹ️ PR Rework - 2026-12-30

## PR Rework - 2026-12-30

Found **3 PRs** needing rework across 7 open PRs (ukiyo-p/ukiyo 6, ukiyo-p/aeon 1) - 3 with unresolved `aeon-review` findings, 0 with the `needs-rework` label.

**Reworked 3** (each one `[ISSUE]`, 0 critical):

- **ukiyo-p/ukiyo#109** (`feat/observability-chokepoint`) - `TraceContext::child()` derived the span id from the root trace id with a counter that resets per parent, so a grandchild landed on `run-7.s1` - the same id as the root's first child - and named itself as its own parent. The id now grows from the parent span's own token (`run-7.s1.s1`). `4d97761 -> 6698b88`
- **ukiyo-p/ukiyo#107** (`feat/durability-requirement-ledger`) - `replay_one` checked the revision chain and the prior value but trusted the record's stored `comparison`, so a corrupted or hand-written trail entry could relabel a relaxation as a strengthening and `is_relaxation()` misreported the audit trail. The comparison is now recomputed from the record's own two policies, and a `Revised` entry that changes nothing is refused. `9eff71c -> ec4be47`
- **ukiyo-p/ukiyo#100** (`feat/replication-worker`) - `trusted_copy` spared the destination's bytes whenever *any* trusted replica of the blob stood on the resource, so a counted legacy record under another identifier kept a mismatched payload in place; every later pass hit `AlreadyExists` and refused, so the deficit could never close. The spare is now gated on the counted replica's id matching `destination_replica(job)`. `abf5394 -> 1eb106a`

**Skipped 4**: #111 (no current receipt - today's feature PR), #106 / #101 / aeon#100 (approve-ready). Every decision came from `scripts/aeon-review-gate.sh rework-pr`, not from logs.

Verification: per-crate and workspace `cargo test` green in each throwaway clone, `cargo fmt --check` clean, `cargo clippy --no-deps -- -D warnings` clean; every new test proven load-bearing by disabling the guard and watching it fail.