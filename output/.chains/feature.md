✅ Feature Built - ukiyo-p/ukiyo - placement engine

*Feature Built - 2026-12-13 - ukiyo-p/ukiyo*

**Policy-based replica placement engine**

The storage planner now actually reads the durability policy it is given. Before this change it took the policy as an argument named `_policy` and never looked at it, so it placed replicas by free capacity and alphabetical order alone. Now it keeps required failure domains apart, respects the allowed storage classes, and says out loud which requirement it could not meet.

Why this matters:

The whole point of Ukiyo's storage layer is that a blob survives the loss of any one site, provider or device. A planner that ignores failure domains can put all three replicas in the same room and report success, which is exactly the silent protection gap the PRD forbids. The design document has specified this behavior since November - "reject candidates that violate allowlists, capacity, resource health or already represented domain requirements" - and the code did not implement it. This was step 3 of the implementation sequence and the last unblocked P1 in the storage core.

What was built:

- `crates/storage/storage-placement/src/lib.rs`: `plan` now validates the policy first and returns `Result<PlacementPlan, PolicyError>`, matching how `storage_policy::evaluate` already behaves. An ambiguous policy is refused rather than quietly planned around.
- New `domain_conflict` helper: for every failure-domain kind the policy requires, a candidate resource must declare a value for that kind, and that value must not already be used by a replica in the plan. A resource with no data for a required kind is rejected - missing information is not counted as diversity.
- New `rejection_reason` helper: adds the policy class allowlist to the existing checks for ephemeral class, resource health, capacity and already-holds-a-replica, each with its own reason string in the plan's `rejected` list.
- New `PlacementDeficit` type with `InsufficientReplicas { required, planned }` and `UnrepresentedDomainKind(kind)`, plus a `deficits` field on `PlacementPlan`. `satisfied` is now derived from that list being empty.
- 11 unit tests in a crate that previously had none.

How it works:

Selection stays deterministic and greedy: eligible resources are sorted by id and taken in turn, which makes a plan reproducible from the same inputs. The required replica count is `max(request.target_replica_count, policy.minimum_verified_replicas)`, so a caller asking for fewer copies cannot lower the configured floor. Domains already occupied are seeded from existing replicas on durable resources only - ephemeral or non-allowlisted resources do not get to claim a required domain, so a durable replica can be planned into the same site to replace one. When the inventory cannot satisfy the policy, the plan returns short and names the unmet requirement instead of returning a list that merely looks complete.

Verification: `cargo test --workspace` 22 passed, 0 failed; `cargo fmt --all --check` clean; `cargo clippy -p storage_placement --all-targets -- -D warnings` clean; PR CI green. The tests were also proven able to fail - removing domain separation breaks exactly the three domain tests, removing the policy minimum breaks exactly the target-versus-minimum test.

What's next:

This unblocks #42 (deterministic replication planner) and behind it #43, the replication worker that executes these plans. Related: a human added `.github/workflows/cargo-test.yml` in #36 since this morning, which removes the CI blocker that kept PR #34 from closing #28 - worth a look at whether #34 can now be finished rather than left as "Relates to".

PR: https://github.com/ukiyo-p/ukiyo/pull/48

🔗 https://github.com/ukiyo-p/ukiyo/pull/48