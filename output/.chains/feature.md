✅ Feature: archive retention + journaled deletion (ukiyo #112)

**Feature Built - 2026-12-30 - ukiyo-p/ukiyo**

Archive retention, and deletion that has to earn its record (issue #87)
A family photo album is deleted by accident, or a cleanup pass decides a blob is no longer
wanted. Until now the archive could destroy content but could not decide whether it was
allowed to: `BlobBackend::delete` removed a payload unconditionally, and `services/janitor`
- the component whose whole job is "safe retention and cleanup; deletion requires policy
checks" - was a one-line README. This ships it. A deletion now happens in two stages.
Releasing content opens a restoration window and removes nothing; purging is the only stage
that destroys bytes, and it cannot run before the window closes. Inside the window, an
undo is a single call that brings the object back with every copy intact and still counted.

Why this matters:
The PRD names accidental deletion as one of four things the archive must survive, and the
accepted, human-reviewed threat model states the goal as "avoid single-copy destructive
operations". Both were aspirations with no code and no test behind them - the archive held
the destructive primitive and none of the safeguard. This came from open GitHub issue #87,
the first candidate the picker returned that no open PR already covered, and it closes it.
It also closes a quieter gap: a cleanup tool with no record of what it deleted is unauditable,
and this one writes a durable audit for every deletion, including which policy decision
allowed it.

What was built:
- `services/janitor/src/lib.rs`: `RetentionPolicy` (how long deleted content stays restorable,
plus `never_delete` pins at object or blob granularity), `Janitor::release` / `restore` /
`purge` / `cleanup_pass`, and a `Refusal` enum where every reason carries the numbers an
operator needs - who still reaches the content, until when, how many verified replicas exist,
and how far short of policy that leaves them.
- `services/janitor/src/record.rs`: the deletion audit - object, blobs, origin, instants and
the decision that permitted it - encoded length-prefix into the job journal's one free-form
field, so an identifier containing a tab, a slash or a newline round-trips instead of being
misread as extra fields.
- `services/janitor/tests/retention.rs`: 12 scenarios against the real filesystem adapter,
covering all five acceptance criteria the issue lists.
- `services/janitor/tests/recovery.rs`: 8 scenarios against simulated fault injection -
interrupted purges, restarted processes, and ledgers that cannot be read.
- `services/janitor/README.md`: the window, the restore procedure, and its limits (OKF v2).

How it works:
The retention window lives in the janitor's ledger rather than in `ReplicaState`, and that is
the choice most worth a reviewer's attention. Because a release removes no bytes, a restore is
a ledger change, not a recovery - so the crate never needs the `DeletePending -> Verified`
transition edge that ADR-0003 deliberately omits (a copy that comes back is supposed to earn
its count with a verified read-back, not because a janitor changed its mind). Purge walks every
copy `Verified -> DeletePending -> Deleted` through `storage_core::transition_allowed`, the same
sequence retirement uses, so the two paths agree on what a policy check is. The durability
guarantee is enforced by refusing to delete any blob another catalog entry can still reach:
a blob is storage shared by whatever points at it, so deleting it takes it from every entry at
once. The refusal's replica counts come from `storage_policy::evaluate` over the blob-scoped
snapshot - the same per-blob scoping the integrity crate's gated scrub already uses - not from
a local tally. An entry protects a blob while it is live, and while it is released but still
inside its own window, which is what lets two albums sharing one photo converge: the earlier
release is refused while the later window is open, and both purge once neither has a promise
left to keep. Durability requirements are fixed when the janitor opens and exposed read-only,
so a retention decision cannot quietly become a relaxed requirement; the report a purge returns
shows the consequence instead of gating on it. Every step is journaled through
`storage_scheduler::JobJournal`, one journal per request, and the journal is the source of
truth: `Janitor::open` rebuilds everything from disk, repeats a delete it cannot prove
finished, skips one it can, and refuses to open at all on a record it cannot read.

What's next:
Reference counting is the honest gap - the catalog records that an entry points at a blob, not
how many do, so a shared blob is refused rather than partly removed; #16's exported inventory
is where that belongs. After that, adoption: the API service (#95) and the storage orchestrator
(#96) are this crate's callers, and #32's restore drills should exercise the window.

PR: https://github.com/ukiyo-p/ukiyo/pull/112

Verification: `cargo test -p janitor` 39 pass; `cargo test --workspace` 340 pass / 0 fail across
41 suites with no existing test modified; `cargo fmt --all -- --check` and
`cargo clippy -p janitor --all-targets --no-deps -- -D warnings` clean; no new external
dependency. Each guard was proven load-bearing by removing it and watching the tests fail, then
restored. The PR is open awaiting CODEOWNER review - not merged.

Skipped, no signal: ukiyo-p/aeon - its only eligible open issue, #90, is already covered by
open PR #100 from this morning's run.