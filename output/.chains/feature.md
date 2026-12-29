ℹ️ ukiyo: durability requirements can no longer be quietly relaxed (#59 → PR #107)

**Feature Built - 2026-12-29 - ukiyo-p/ukiyo**

Pinned durability requirements (issue #59, REQ-STO-006)

Ukiyo promises each archived object a certain number of verified copies, on a
certain spread of failure domains, in certain storage classes. Until now nothing
guaranteed that promise survived the pipeline. Any stage that was handed the
durability requirement could quietly build an easier version of it, and the
archive would then report itself healthy because the weaker number was met. This
adds the piece that holds the requirement in one place and refuses to be talked
out of it: a requirement is pinned to a blob, and the only way it changes is a
revision-checked action that records the prior value, the new value, and who said
why.

Why this matters:
The PRD states REQ-STO-006 as "deficits visible; requirements never silently
relaxed", and initial acceptance says a failure never reduces the verified replica
count. Deficit visibility was already built (issue #13, and the scrub gate that
merged today in #81); the enforcement half was the gap, and `StoragePolicy` was a
plain struct with public fields handed straight to the planner, the repair pass,
the drain and the scheduler. The new test proves the hole was real, not
hypothetical: `plan()` handed a requirement of one copy for a blob held to two
returns `satisfied: true`, lists the blob as already converged, and schedules
nothing at all.

What was built:
- `crates/storage/storage-requirement/src/lib.rs`: `PinnedRequirement` with
  private fields, so the only requirement a caller can touch is a clone and
  mutating it changes nothing the ledger remembers.
- `RequirementLedger`: `pin`, `change`, `evaluate`, `evaluate_for`, `outstanding`,
  `is_met`, `verify`, `replay`.
- `evaluate_for` is the gate: a stage measured against the recorded requirement,
  or a harder one, is fine; a stage that shows up with an easier one gets an
  explicit refusal naming every axis it dropped.
- `ChangeAuthorization` and `RequirementRecord`: a blank reason or a blank author
  is refused before a change can even be built, and every authorized change
  appends an ordered, append-only record carrying prior value, new value,
  direction, reason, author and time.
- `outstanding`: obligations are recomputed from snapshot facts on every call, and
  no field anywhere can be written "satisfied", so a paused scheduler, a withheld
  quarantine, a draining resource or a retirement leaves the same deficit visible.
- `verify` / `replay`: a restored trail is not trusted because it exists. A gap, a
  repeated revision, a `prior` that does not chain, or a double pin is refused,
  because a trail with a hole in it is indistinguishable from a deleted relaxation.
- `crates/storage/storage-requirement/tests/stages.rs`: six tests driving the real
  `plan`, `apply_gated_scrub`, `plan_repairs`, `commit_repair`, `mark_draining`,
  `plan_drain`, `retire_resource` and `admit` entry points.

How it works:
Relaxation is judged by difficulty of satisfying the requirement rather than by
field equality, across all three axes: a lower minimum count, a dropped required
failure-domain kind, and a wider storage-class allowance. That last one runs the
opposite way from intuition - removing `allowed_classes` is a relaxation, because
`None` means every class counts again and a copy the operator excluded starts
closing the deficit. An axis that got easier makes the whole candidate a
relaxation even if another got harder, so a change that drops the count while
adding a domain kind cannot pass as "stronger overall". Satisfaction is never
caller-supplied: the ledger evaluates the blob's own copies through
`storage_policy::evaluate`, so two copies on one resource still count as one
location, matching what #79 landed. The work is strictly additive - no existing
crate file is edited, no `docs/**` file is touched, and the crate adds no external
dependency. Verified with `cargo test -p storage_requirement` (24 pass),
`cargo test --workspace` (325 pass / 0 fail across 40 suites), `cargo fmt --all
--check` and `cargo clippy ... -- -D warnings` clean. Each guard was then disabled
one at a time to confirm the tests actually catch it, and restored.

What's next:
The four stages still accept `&StoragePolicy`, so the follow-up is the mechanical
signature migration to the pinned handle, per crate - disclosed in the PR body
rather than bundled here. No production path on `main` derives a weaker policy
today, so nothing is left broken in the meantime.

PR: https://github.com/ukiyo-p/ukiyo/pull/107

Also this run: `ukiyo-p/aeon` was skipped. Its only eligible open issue, #86 (mise
for local dev environments), is already covered by open PR
https://github.com/ukiyo-p/aeon/pull/98.