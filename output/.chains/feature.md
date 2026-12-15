✅ Feature built: ukiyo-p/ukiyo

*Feature Built - 2026-12-15 - ukiyo-p/ukiyo*

**Deterministic replication planner**

Ukiyo can now work out on its own which copies of a blob still need to be made to meet its durability policy. Given the policy, the current state of every replica, and the resources placement offered, the planner returns an exact list of copy jobs - plus anything it recognized but held back, and any gap it could not close. It is pure logic: no I/O, no randomness, same inputs in, same plan out.

Why this matters:
`storage_replication` was a single comment line, so the step between "policy requires 3 verified copies" and "here are the copies to make" had no owner, and the replication worker (#43) had nothing to consume. The PRD's initial acceptance explicitly requires deterministic planning, and REQ-STO-002 requires that only verified replicas count. A planner that read raw replica counts would let a corrupt or still-verifying copy cancel real work and quietly leave an archive under-protected; this is the piece that turns a reported deficit into scheduled work.

What was built:
- `crates/storage/storage-replication/src/lib.rs` (was a 1-line stub): `plan(policy, limits, placements, snapshot)` with `ReplicationLimits`, `BlobPlacement`, `ReplicationJob`, `ReplicationPlan` and `PlanError`, plus 13 unit tests where the crate had none
- `crates/storage/storage-replication/Cargo.toml`: path deps on `storage_model` and `storage_policy` only - no workspace manifest change, no file shared with an open PR
- Plan output splits four ways: `jobs` (start now, in execution order), `deferred` (work a limit held back, with the limit named), `converged` (blobs already at policy, zero work), `unschedulable` (deficits the offered targets cannot close, with the reason)
- Each job carries the requirement it closes, e.g. `1 of 3 verified replicas` or `unrepresented failure-domain kinds: Provider`, so a plan is explainable without re-deriving it

How it works:
Blobs are planned in `BlobId` order through a `BTreeMap`, so the order a caller offers them cannot change the plan. Per blob it calls `storage_policy::evaluate` instead of restating the rule, so "verified" means exactly what policy means - Verified state, verified, healthy, available, on a durable resource. It then walks the offered targets, simulating a verified replica on each and re-evaluating, and stops the moment the blob is compliant: that is why a plan never schedules a copy policy does not need and never schedules away a surplus. Concurrency and byte limits (REQ-STO-010) are applied last in the same deterministic order, and what they hold back is deferred and reported rather than dropped, with `satisfied` going false. Targets that cannot hold a counting replica (ephemeral, offline, absent from the snapshot) are skipped, and an `Unsatisfiable` policy plans zero copies and names why instead of burning budget on an inventory gap.

Validation: `cargo test --workspace` 24 passed / 0 failed (13 new), `cargo fmt --all --check` clean, `cargo clippy -p storage_replication --all-targets -- -D warnings` clean, PR CI check `test` green. The suite was mutation-checked: removing the stop-when-compliant break fails exactly the three tests bounding copy count, removing the non-counting-target skip fails exactly that skip's test, and swapping the ordered map for offer-order iteration fails exactly the order-independence test. All three reverted before push.

What's next:
The replication worker (#43) can now consume these plans and execute them through the journaled job layer; it asks placement for targets and hands them over, which keeps this crate independent of the placement API #48 is changing (`PlacementPlan` → `Result<..>`). `docs/architecture/storage-resilience-core.md` still needs a "Replication planning" section - suggested text is in the PR body, held back because #33 and #34 are both mid-edit on that file.

PR: https://github.com/ukiyo-p/ukiyo/pull/51

🔗 https://github.com/ukiyo-p/ukiyo/pull/51