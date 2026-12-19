✅ Feature Built - ukiyo-p/ukiyo

*Feature Built - 2026-12-19 - ukiyo-p/ukiyo*

Migration reconciliation test suite

Ukiyo's storage layer moves a copy of an object between resources in four steps: copy, read-back verify, commit, retire. Nothing tested what happens when that sequence is interrupted. This adds a suite that runs the migration for real against simulated storage, kills it at every point a process could die, and then checks the archive is still whole when it restarts.

Why this matters:
The migration state machine (#12) landed with unit tests, but it is deliberately pure - the caller moves the bytes and reports what it observed, so the crate's own tests never touched storage. The claim that an interrupted migration converges without data loss, and that a source is never retired before its destination is verified and committed, was argued in a doc comment rather than proven. Its blockers cleared today: the simulated backend (#58) and the local-fs adapter (#61) both merged, which made #31 buildable. It was the last piece of storage-tier test coverage with all its dependencies in place.

What was built:
- crates/storage/storage-migration/tests/reconciliation.rs (new, 9 tests): an executor that drives copy-verify-commit-retire through the BlobBackend trait, journaling a begin checkpoint before each side effect and a completion checkpoint after it, plus invariant helpers that run at every interruption point rather than only at the end
- crates/storage/storage-migration/Cargo.toml: dev-dependencies on the simulated adapter and the backend contract; no new external crate, and no cycle
- tests/migration/README.md: was a two-line stub; now names the executable suite, lists the nine scenarios and states the invariants, following tests/storage-contract/README.md

How it works:
A run can be stopped at eight points - before and after the side effect of each of copy, verify, commit and retire. Stopping drops the in-memory job and keeps only what a crash keeps: the journal file, the stores and the snapshot. Resuming reopens the journal from disk, folds the records back through MigrationJob::resume, and repeats whatever it cannot prove finished; the test then compares the result against an uninterrupted reference run and requires identical inventory and identical stored bytes. Three executor rules turned out to be load-bearing, and each is pinned: an existing destination payload is not a copy failure, because blobs are immutable and the read-back is what decides whether it is the crashed run's copy; the snapshot marks the source Deleted before the bytes are removed, so a crash in between leaves garbage rather than a counted replica with no bytes; and plan revalidation happens only from Planned. Five mutations were run against the suite to confirm the assertions bite, and all five were caught and reverted. Fixed clock, no randomness, latency accounted rather than slept.

What's next:
#30 (failure-injection scenarios) can reuse this shape, but needs a fault surface the local-fs adapter does not have, so it stays separate. When services/storage-orchestrator stops being a stub, these scenarios are its spec. At 1139 insertions the PR is over the 500-line auto-merge cap, so it needs the auto-merge-large label to merge unattended.

PR: https://github.com/ukiyo-p/ukiyo/pull/63 (CI `test` green in 15s, mergeable, mergeStateStatus CLEAN, `Closes #31` verified a real open issue)

🔗 https://github.com/ukiyo-p/ukiyo/pull/63