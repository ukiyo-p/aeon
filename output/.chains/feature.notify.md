✅ Feature Built - ukiyo-p/ukiyo

**Feature Built - 2026-12-31 - ukiyo-p/ukiyo**

Operator protection view and repair lever

Ukiyo keeps several copies of every stored object, on different machines and in different locations, and it tracks whether each object still has the number of good copies it promised. Until today those facts existed but lived five places apart, so answering "what is under-protected right now, and is anyone fixing it" meant reading each subsystem and comparing by hand. There is now one place that assembles the whole picture, and one lever in it: an operator can see every object's standing, what work is already in flight, and what repair is owed - and ask for that repair to start.

Why this matters:
The archive's core promise is durability, and a promise nobody can read is not operational. The missing piece was not the data - durability deficits, integrity scrubs, the replication worker and the requirement ledger all landed in the last two weeks - it was the reconciliation, which is exactly where a wrong answer hides. Open GitHub issue #74 became eligible this morning when its two blockers (#59 enforcement and #43 the replication worker) merged as PRs #107 and #100, so the underlying data finally existed to aggregate.

What was built:
- `crates/storage/storage-operator/src/lib.rs`: the view. Per-object status (verified copies vs requirement, the shortfall, which failure-domain kinds are missing), per-copy standing (counted or not, and why), a resource inventory, drain and migration progress including how long a source must still wait, and the owed repair work as proposals.
- Two findings no subsystem could ever report on its own: an object that is short while *no* planned restore or copy names it - so nothing in flight is expected to close it - and an object with copies but no durability requirement pinned at all.
- `ProtectionStatus::render()`: deterministic text output, one line per item, the seam a future CLI or dashboard consumes.
- A disclosure gate: reasons are bounded and control-escaped, key-shaped strings are replaced and counted, a name that is about key material is withheld, and capability labels and failure-domain values are never shown at all - only counted.
- `crates/storage/storage-operator/tests/operator_view.rs`: 20 integration tests driving the real ledger, scrub gate, repair planner, drain planner, scheduler and journal.
- `Cargo.toml`: one workspace member line. Strictly additive - no existing file was edited.

How it works:
The view measures rather than relays: each object's standing is recomputed from the snapshot through the requirement ledger, so a replication plan that believes it converged cannot mark a still-short object healthy, and a scrub report whose findings were never applied to the snapshot is refused outright instead of rendering one copy as both counted and corrupt. Repair is inert by design - `trigger_repairs` returns the same list a viewer sees, gates it on an operator grant, refuses an observer by name, and writes nothing: the next read is what says whether the archive caught up. Access control lives at that one door rather than per directive, so a read-only caller cannot half-use it. Every free-text string reaching the report passes one gate, and each change it makes is counted, because a silent redaction is indistinguishable from a subsystem that reported nothing.

Verification: 27 tests in the crate, 396 across the workspace, `cargo fmt --check` and `clippy -D warnings` clean. Two guards were mutation-tested - disabling the key-material name refusal and disabling the unapplied-scrub check each fail their test, then were reverted.

What's next:
PR #119 needs CODEOWNER review; it is the seventh open bot PR in the queue, so review throughput - not issue supply - is the constraint. When `services/api` (#95) or the web client (#73) land, this is what they render. On ukiyo-p/aeon the sweep shipped nothing: its eligible ai-build work (#102, one run-log fact-set across every skill) needs a 13-file conversion of the skill runner plus its parity gate, which did not fit this run's remaining budget - the hand-off is logged for the next run.

PR: https://github.com/ukiyo-p/ukiyo/pull/119