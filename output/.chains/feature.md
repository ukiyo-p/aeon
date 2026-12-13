✅ Feature Built - ukiyo-p/ukiyo - storage backend contract

*Feature Built - 2026-12-13 - ukiyo-p/ukiyo*

**Storage backend contract and conformance suite**

Ukiyo now has a single written-down definition of what a storage backend must do, and an automated suite that checks any backend against it. Until now the two adapter crates were one-line scaffolds with nothing to implement, so there was no agreed answer to questions like whether a second write overwrites a blob or whether deleting a missing blob is an error.

Why this matters:

The architecture doc has listed "backend contract and simulated backend" as step 4 of its implementation sequence since November, and three later issues (the local filesystem adapter #29, the fault-injection simulator #25, the failure-injection scenarios #30) all sit behind it. Without a contract, each adapter would have invented its own semantics for immutability, verification and durability, and the resilience layer above them could not trust a "verified" replica to mean the same thing across providers. This was the next unblocked P1 in the roadmap, and it unblocks the three that follow.

What was built:

- `crates/storage/storage-backend`: new crate defining `BlobBackend` - `put`, `get`, `verify`, `sync`, `delete`, `list` and a `capabilities` declaration - plus `BackendError` (NotFound / AlreadyExists / Unavailable), `VerificationOutcome` and `StoredBlob`.
- `crates/storage/storage-contract`: the conformance suite. Eight public functions, one per contract rule, each taking a `Conformance { name, make }` factory so a backend plugs in without rewriting an assertion.
- `crates/storage/storage-contract/src/reference.rs`: `InMemoryBackend`, a backend that satisfies the contract by construction, used to validate the suite itself and as the worked example for adapter authors.
- `crates/storage/storage-contract/tests/conformance.rs`: the eight rules wired as separate tests, so a failure names the rule.
- `tests/storage-contract/README.md`: was a two-line stub; now the rule table plus a four-step guide to adding a backend.
- `docs/architecture/storage-resilience-core.md`: new "Backend contract" section, version bumped 3 to 4 with OKF review metadata reset to proposed/unreviewed per the producer rules.

How it works:

Three semantics were decisions, not defaults. `put` is create-only, because blobs are immutable - a second write reports `AlreadyExists` rather than silently replacing a payload other replicas may have verified. `verify` returns `Matched` or `Mismatched` as a normal result and reserves errors for absent blobs and failed I/O, so corruption becomes a `VerificationStatus::Failed` fact the policy layer can count instead of an exception that aborts a migration. `delete` succeeds on an absent blob, so cleanup replays safely after an interruption. Durability is declared rather than assumed: `sync` is the barrier and `capabilities().durable_reopen` says whether synced writes survive reopening, and the reopen rule is skipped for backends that say no instead of passing them by accident. I also checked the suite can actually fail - a throwaway crate outside the repo supplied an overwriting backend and a descending-`list` backend, and the matching rules failed naming both the backend and the rule while the rest passed.

What's next:

One acceptance criterion is **not** met and needs a human. #28 asks that CI run the suite; this repo has no Rust CI workflow at all, and GitHub rejected the push because the automation token has no `workflow` scope. The workflow file is in the PR body ready to paste, and adding it closes #28 - that is why the PR says "Relates to" rather than "Closes". Note it deliberately omits clippy: `storage_scheduler::validate_transition` has a pre-existing `match_like_matches_macro` lint from #27 that would make it red on main. After that, #29 (local filesystem adapter) is the natural next step and now has a contract to build against.

PR: https://github.com/ukiyo-p/ukiyo/pull/34

🔗 https://github.com/ukiyo-p/ukiyo/pull/34