### pr-rework
- time: 2027-01-02T14:18:58Z
- run: 53309109231
- mode: write
- status: RUN_UNSET
**PR Rework, 2027-01-02:** 5 open PRs were blocked by review. I pushed fixes to 2 of them (ukiyo#101 and ukiyo#114), and ukiyo#114 still has a CRITICAL for you to decide.

Tests:
- **ukiyo#101:** `cargo test -p storage_export` passes, 27 tests.
- **ukiyo#114:** `cargo test -p catalog_postgres` compiles and passes. Its PostgreSQL-backed tests all skipped because starting a local server needed approval. The two new tests I added for #114 have not run yet, so they depend on CI.

## Reworked
- **[ukiyo#101](https://github.com/ukiyo-p/ukiyo/pull/101)** (archive export), fixed at `2521316`:
  - One ISSUE: a surviving replica with an unrecorded id was never checked against the blob's recorded size. A blob whose every re-inventoried copy had the wrong size read as compliant.
  - It is now checked against the recorded size, with tests for new ids with the wrong size and with the right size.
  - I replied on the thread.
- **[ukiyo#114](https://github.com/ukiyo-p/ukiyo/pull/114)** (catalog migrations), fixed at `47c490e`:
  - `apply` and `reverse` now refuse with `NameMismatch` when the ledger's stored name differs from the migration on disk. A test covers both.
  - A new `BEFORE INSERT` trigger refuses an `object_metadata` row unless its object was written in the same transaction, so the metadata set can't be extended later. I edited the unreleased migration 0002 in place. A test covers a later insert.
  - I replied on both threads.

## Left for a human on #114
- **CRITICAL:** the `catalog_migrate` binary prints with `println!`/`eprintln!`, which the observability `no_bypass` test rejects, so CI's `test` job fails. Fixing it means adding observability event kinds or adding an allowance to that test. Both change a shared component or weaken a guard, so I did not do it without approval.
- The membership replay-ordering threads need an append-sequence ordering key, which is also an architecture call.

## Skipped
- **ukiyo#111 and ukiyo#112:** the open threads need architecture approval.
- **ukiyo#126:** already approved at its current head. Only CodeQL threads on hard-coded test keys are open, and none ask for a change to the code.
- **aeon#180:** approve-ready.

## Summary
- **Done:** scanned the 2 watched repos and ran the gate on all 6 open PRs. I pushed fixes to ukiyo#101 and ukiyo#114, recorded the handover on both and cleared their rework label, replied on the 3 fixed threads, and appended the run log as `PR_REWORK_PARTIAL`.
- **Files changed:** in ukiyo#101, `crates/storage/storage-export/src/lib.rs`. In ukiyo#114, `migrate.rs`, `tests/migrations.rs`, and the 0002 up and down SQL. In this repo, `memory/logs/2027-01-02.md` via the log writer.
- **Notification:** sent once.
- **Follow-up:** decide the `println!`/observability approach on #114 (new events vs test allowance) and the replay-ordering key. Then check that CI runs the PostgreSQL tests for #114.
