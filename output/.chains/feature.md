✅ Feature built: local filesystem storage backend (ukiyo-p/ukiyo)

*Feature Built - 2026-12-18 - ukiyo-p/ukiyo*

Local filesystem storage backend

Ukiyo's storage layer now has a backend that actually keeps data. Until now the only working implementation of the blob interface was an in-memory reference whose purpose is testing the contract itself, so nothing could be stored on a real disk. This adds the local filesystem adapter: payloads are files under one directory, written atomically and never overwritten.

Why this matters:
The backend contract merged yesterday (#34) and the simulated fault backend opened yesterday (#58), but neither persists - the reference lives in memory and the simulator declares itself non-durable on purpose. Replication, migration, integrity scrubbing and restore all need a backend that survives a restart before they can be exercised end to end, and there was none. This is sequence item 5 in `docs/architecture/storage-resilience-core.md` and the last unblocked P1 in the storage tier: every other open roadmap issue is either covered by one of the six open PRs or waiting on an architecture decision.

What was built:
- `crates/storage/adapters/local-fs/src/lib.rs`: `LocalFsBackend` implementing all seven `BlobBackend` methods over a root directory, plus the reversible identifier encoding that maps a blob id to exactly one filename component and the layered durability barriers (`put` flushes before publishing, `sync` is the strict barrier, `delete` reports a refused flush)
- `crates/storage/adapters/local-fs/tests/conformance.rs`: the eight shared contract rules run against this adapter, including `synced_writes_survive_a_reopen`, which both existing backends skip
- `crates/storage/adapters/local-fs/Cargo.toml`: path deps on `storage_backend` and `storage_model`, dev-dep on `storage_contract`. No new external dependency, no workspace manifest change.
- 13 unit tests covering the documented layout, failure paths and concurrency

How it works:
A write goes to a uniquely named temporary file, is fsynced, and is published with a hard link to its final name. A hard link fails when the name is taken, so create-only holds even when writers race for the same blob: exactly one wins, the loser reports `AlreadyExists`, and no reader can ever see a half-written payload. Identifiers are percent-encoded, so nothing escapes the blob directory through `../` or a separator, and uppercase is escaped too so two ids differing only by case stay distinct on a case-insensitive filesystem. Error mapping is deliberate: an unusable resource reports `Unavailable` rather than `NotFound`, so a disk that is down is never mistaken for a replica that is legitimately missing. Five load-bearing rules were mutation-checked and reverted; publishing with `rename` instead of `hard_link` turned the race test from 1 winner into 8.

What's next:
#46 (contract suite in CI) has its last criterion met once this merges, since `cargo test --workspace` in CI now runs the conformance suite against a persisting backend. #30 and #31, the failure-injection and reconciliation suites, are waiting on #58. After those, the tier needs the executor that performs copies and read-backs through these backends.

PR: https://github.com/ukiyo-p/ukiyo/pull/61

🔗 https://github.com/ukiyo-p/ukiyo/pull/61