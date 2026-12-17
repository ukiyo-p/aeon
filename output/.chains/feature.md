✅ Feature built: ukiyo-p/ukiyo

*Feature Built - 2026-12-16 - ukiyo-p/ukiyo*

**Safe resource drain and retirement**

A storage resource - a disk, a host, a provider account - can now be taken out of service without putting the archive at risk. `mark_draining` stops it receiving new copies, `plan_drain` works out which copies have to move and where they can go, and `retire_resource` refuses to switch the resource off until nothing is left on it.

**Why this matters:**
The model already declared `Draining` and `Disabled` resource states, but no code in the workspace ever put a resource into either one, so decommissioning hardware had no code path at all - the only option was to delete the resource from the inventory and hope. REQ-STO-011 (safe drain and retirement) was the one P1 requirement filed yesterday whose dependency is already closed, and it was unimplemented rather than half-done.

**What was built:**
- `crates/storage/storage-migration/src/drain.rs` (new): `mark_draining`, `plan_drain`, `retire_resource`, `DrainPlan`, and a `DrainError` where every refusal carries its reason. `DrainPlan::job_id` gives each copy a stable journal identity; `DrainPlan::pending` reports what a restarted drain still has to move.
- `crates/storage/storage-migration/src/lib.rs`: module wiring and crate-root re-exports; `migratable` became `pub(crate)` so the drain reuses the existing single definition of "can this copy seed a migration".
- 15 new tests, including one that runs a whole drain end to end through the existing `MigrationJob` and then retires the resource.

**How it works:**
The plan is built against a simulated copy of the snapshot - each copy lands as a verified replica and its source is deleted as the plan grows - so free capacity and same-blob collisions are accounted across the whole drain instead of one copy at a time, and the durability policy is then evaluated against the state the drain would actually produce. If that end state is not compliant the plan is refused outright with the policy report attached: a blob with a single copy cannot be drained onto one destination, that is replication's job first. Copies that are in flight, corrupt, quarantined or unreadable halt the plan rather than being skipped, because skipping one would delete a copy the policy counts. Destinations stay an input rather than a call into `storage_placement`, which keeps this clear of the placement rewrite in flight as PR #48, and each copy still executes through `MigrationJob` so the existing copy-verify-commit gates and journal recovery apply unchanged.

**What's next:**
#54 stays open - its last criterion wants drain scenarios in the backend contract suite, which needs the contract crate from PR #34, still the highest-leverage unmerged PR on the repo (it gates five issues). One question is flagged for review in the PR body: marking a resource draining drops its copies from the counted total immediately, so if REQ-STO-002 constrains counted replicas rather than physically present copies, the eligibility rule is what has to change.

PR: https://github.com/ukiyo-p/ukiyo/pull/56

🔗 https://github.com/ukiyo-p/ukiyo/pull/56