✅ Feature built - ukiyo-p/ukiyo

*Feature Built - 2026-12-20 - ukiyo-p/ukiyo*

**On-disk failure injection for the local-fs backend**

Eight new test scenarios drive a real placement plan onto three filesystem resources and then damage one: a resource whose blob directory cannot be written, a payload overwritten in place, a payload truncated to half its length, a payload whose file is simply gone, and the half-written remains of a `put` that was interrupted. Each asserts what the archive looks like afterwards, not just the error the disk returned.

Why this matters:
The storage stack's whole promise is that a fault becomes a visible deficit instead of a quiet one (REQ-STO-006). That was already tested - but only against the simulated backend, which injects faults through a control plane and holds payloads in memory. `local-fs` is the only backend that actually persists, and the one an operator will run, and nothing had shown that a real fault on a real disk propagates through `storage_policy::evaluate` the same way. The gap mattered most for one distinction: a resource that is *down* must answer `Unavailable`, never `NotFound`, because `NotFound` is what a caller turns into a missing-replica record - and that is how a dead disk becomes a permanently relaxed durability requirement.

What was built:
- `crates/storage/adapters/local-fs/tests/failure-injection.rs` (new, 623 lines): 8 scenarios sharing the executor shape of `adapters/simulated/tests/placement.rs` - plan, copy, recheck, evaluate - so the two suites read as one argument over two backends.
- `crates/storage/adapters/local-fs/Cargo.toml`: three dev-dependencies on crates already in the workspace (`storage_core`, `storage_placement`, `storage_policy`), mirroring the simulated adapter. No new workspace member, no production code changed.
- `tests/failure-injection/README.md`: was a two-line stub. Now maps which suite covers which fault on which backend, records why the two backend suites are deliberately not one parameterized harness, and says how to add a scenario.

How it works:
Faults are ordinary filesystem operations rather than an injected control plane, because that is what makes them real. A resource goes offline by putting a regular file where `blobs/` has to be - no permission bit is involved, so the suite behaves identically for root and for an unprivileged user, on the runner and locally. Damage is a `write` over the published payload, truncation writes half of it, loss removes the file, and an interrupted write is a `<id>.<pid>.<n>.tmp` planted under a foreign pid so no write the test performs can collide with it or clean it up. Every scenario then runs `storage_policy::evaluate` and asserts `verified_replica_count` and `replica_deficit`, so a fault that failed to reach the accounting would fail the test. Clocks are one fixed constant and each test gets its own temporary roots, so runs are reproducible.

What's next:
This is `Relates to #30`, not `Closes`. The remaining piece is journal-backed: #30 wants each scenario reconciled through `JobJournal`, and crash-mid-migration already lives in `storage-migration/tests/reconciliation.rs` (#63) against the simulator only. Re-driving that against `local-fs` is the natural follow-up. Two smaller ones - the executor scaffolding is a deliberate near-duplicate of `placement.rs` and should be extracted if a third adapter lands; and `tests/storage-contract/README.md` still claims "There is no Rust CI workflow in this repository yet", which `cargo-test.yml` makes false. That correction was left out to keep this to one change, and it is now three runs old.

PR: https://github.com/ukiyo-p/ukiyo/pull/67
CI green (`test` 22s, both Aikido checks). `mergeStateStatus=CLEAN`, no review yet. 673 lines, so it is over auto-merge's 500-line cap and needs either a human merge or the `auto-merge-large` label - a call this run did not make. `cargo test --workspace` 142 → 150 passed, `cargo fmt --all --check` and `clippy -D warnings` clean. Four mutations run against the adapter and the suite's own accounting helper, all four caught, all reverted before push.

🔗 https://github.com/ukiyo-p/ukiyo/pull/67