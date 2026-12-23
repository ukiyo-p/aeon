✅ Feature built - ukiyo-p/ukiyo

*Feature Built - 2026-12-23 - ukiyo-p/ukiyo*

**The backend contract now requires a deleted blob to leave no trace**

Ukiyo's storage layer keeps every provider behind one small interface, `BlobBackend`: `put`, `get`, `verify`, `sync`, `delete`, `list`, `capabilities`. A shared conformance suite checks any adapter against the same observable behaviour, so adding a backend means writing the adapter, not rewriting the assertions. This adds the one rule that was missing from `delete`.

Why this matters:
The suite already proved that `delete` makes a blob unreadable and that deleting twice succeeds, and separately that `list` reports what is stored in identifier order. It never proved the two agree. No rule looked at `list` after a `delete`, and none stored under an identifier a `delete` had freed - so a backend that kept a tombstone passed all eight existing rules. Both halves are load-bearing: `list` is how reconciliation compares two backends, so a tombstone is read as a copy that is still there when it is not; and cleanup is exactly what an interrupted migration replays before retrying a copy, so an identifier that stayed refused as `AlreadyExists` after a successful delete would make the retry impossible rather than merely slow.

What was built:
- `crates/storage/storage-contract/src/lib.rs`: new rule `delete_leaves_no_trace` - store two blobs, delete one, then assert the listing holds exactly the survivor with its size, and that storing again under the deleted identifier succeeds and reads back.
- `crates/storage/storage-contract/tests/conformance.rs`, `crates/storage/adapters/simulated/tests/conformance.rs`, `crates/storage/adapters/local-fs/tests/conformance.rs`: one `#[test]` each, wired in the same position as every other rule.
- `tests/storage-contract/README.md`: a row in the Rules table, which is the index a new adapter author works from.

How it works:
50 insertions across 5 files, and no production behaviour changes - the in-memory reference, the fault-and-latency simulator and the local filesystem adapter all already satisfied the rule, so this closes a hole a *future* adapter could fall into without any test going red. The rule was mutation-verified in both halves rather than assumed: making the reference backend retain a tombstone under a name no read path accepts fails only `delete_leaves_no_trace` (the other eight pass, because `delete_removes_and_replays` never lists and `list_reports_sizes_in_ascending_order` never deletes); making it remove the payload correctly but permanently refuse a deleted identifier also fails only the new rule (`put_is_create_only` passes, because it never deletes first). Each mutation was reverted and the suite re-run green.

What's next:
`cargo test --workspace` is now 145 passed against a 142 baseline, with `cargo fmt --all --check` clean - the two commands `cargo-test.yml` runs. One thing deliberately left alone and named in the PR body: `docs/architecture/storage-resilience-core.md` still calls the simulator and the local-fs adapter follow-up work, though #58 and #61 merged both. It is an OKF document with `human_reviewed: true`, so correcting it resets that certification and un-approves a document reviewed on 2026-12-17 - a human call, not a rider on a test PR.

PR: https://github.com/ukiyo-p/ukiyo/pull/71

🔗 https://github.com/ukiyo-p/ukiyo/pull/71