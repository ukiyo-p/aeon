ℹ️ PR Rework - 2026-12-19

*PR Rework - 2026-12-19*

Found 1 PR with unresolved review findings.
Reworked 1: ukiyo-p/ukiyo#51 (pushed bacfda7)
Skipped 2 (already approved / bot-authored)

#51 [ISSUE] crates/storage/storage-replication/src/lib.rs:141 - the planner treated any rise in `verified_replica_count` as progress, so it scheduled a copy that closed no requirement when the only gap was an unrepresented failure-domain kind. `plan()` now requires the simulated copy to shrink `replica_deficit` or drop a kind from `missing_domain_kinds`. Two new unit tests; `cargo test --workspace` 26/0, fmt and clippy clean.