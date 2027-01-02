### pr-rework
- time: 2027-01-02T09:52:30Z
- run: 53280512975
- mode: write
- status: RUN_UNSET
I reworked one PR, ukiyo-p/ukiyo#114. It needs CI to confirm the fixes, because none of the PostgreSQL-backed tests ran here. Starting a local PostgreSQL server needed approval I didn't have, so those tests skipped. The code compiles and the tests that don't need a database pass. The new migration-script tests are among the ones that ran. The new database tests (column collation and the object insert race) and the existing database suites are the ones CI has to run.

## Result

The fleet scan covered 7 open PRs and found 4 needing rework. I reworked #114 and pushed bb3ab79 to its branch.

| PR | Gate result | Action |
|---|---|---|
| [ukiyo#114](https://github.com/ukiyo-p/ukiyo/pull/114) | `rework:blocked` | Reworked, 5 of 6 threads fixed |
| ukiyo#137, aeon#180 | `skip:approve-ready` | Skipped |
| ukiyo#126 | `skip:no-current-decision` | Skipped |
| ukiyo#101 | `rework:blocked` | Skipped: both threads were already answered last run, so `pr-review` has to verify and close them |
| ukiyo#111, ukiyo#112 | `rework:blocked` | Skipped: the open threads need human architecture calls (key export and identity pinning; janitor purge, lock and crash design) |

What changed in #114 (5 issues, 0 critical):
- **Collation:** every identifier column in the first migration is now `COLLATE "C"`, so ordering and keyset paging match Rust. A schema test checks it.
- **Insert race:** an object insert that loses a race with different content now returns `IdentityImmutable` instead of `AlreadyExists`. A two-writer test covers it.
- **Migration scripts:** a reverse script whose name differs from its forward script's is refused, which also covers two reverse scripts for one version. Two tests cover it.
- **Torn reads:** objects and their metadata are read in one SQL statement, so there is no second query to tear and the `expect()` panic is gone.
- **Isolation level:** the membership append transaction sets `READ COMMITTED` explicitly.

One thread is left for a human: the membership replay order. It sorts events by time, then event ID. A same-second grant and revoke can be refused, and a backdated change after a revocation can be accepted. A real fix needs an append-sequence ordering key, which changes the schema and the contract. That is an architecture call, so I did not guess at it.

I also:
- replied on the five fixed threads,
- recorded the handover and cleared the label for #114,
- appended the log entry (`PR_REWORK_PARTIAL`),
- sent the notification.

## Summary
- **Reworked:** [ukiyo-p/ukiyo#114](https://github.com/ukiyo-p/ukiyo/pull/114), bb3ab79.
- **Files modified in the PR:**
  - `migrations/0001_catalog_identities.up.sql`
  - `crates/catalog/adapters/postgres/src/{lib,migrate,introspect}.rs`
  - `crates/catalog/adapters/postgres/tests/{migrations,concurrency}.rs`
- **Log:** `memory/logs/2027-01-02.md`.
- **Follow-ups for the operator:**
  - Confirm CI runs the PostgreSQL rules green on #114.
  - Decide the membership replay ordering key for #114.
  - Approve or redirect the architecture threads on ukiyo#111 and #112.
  - `pr-review` still needs to re-review #101 and close its answered threads.
- **Not committed:** `Cargo.lock` is untracked in the clone, so I left it out of the commit.
