✅ Feature built: ukiyo catalog persistence

**Feature Built - 2026-12-30 - ukiyo-p/ukiyo**

The archive catalog finally has one place to live
The archive keeps a catalog: who has an account, which devices are enrolled, which
albums exist, which families share them, and which encrypted object each catalog entry
points at. Until now nothing owned that state durably - `migrations/README.md` said
"schema migrations will be added as the model stabilizes" and no component could read
or write a catalog row. This adds the persistence boundary, the first two migrations,
and a PostgreSQL backend, alongside an in-memory one, both held to the same 14 rules.

Why this matters:
Issue #94 was filed because every queued feature needs a catalog and none of them owns
one: #72 (accounts and authentication) must persist users, devices and sessions; #18 and
#22 must persist albums and membership; #19 and #20 must persist object entries and
their authorized metadata; #16 must enumerate the catalog for the inventory and recovery
export. Without a boundary each of those would have invented its own storage and its own
meaning of "immutable". The catalog domain model landed in `crates/archive-core` (#91,
closed 2026-12-29), so #94's blocker was cleared and the work was genuinely unblocked.
Worth noting for the run history: #94 had been skipped in four earlier passes on the
grounds that the runner has no PostgreSQL and the acceptance criteria were unverifiable.
That was wrong - PostgreSQL 16 server binaries and Docker are both present on these
runners - so this run started a real cluster, applied the migrations to it, and ran the
suite against it instead of shipping unverified storage code.

What was built:
- `crates/catalog/catalog-store`: the `CatalogStore` trait - create-only inserts for user,
  device, family, vault, album and object, membership event appends, identity reads,
  album listings, a user's reachable objects, and keyset-paginated enumeration in
  ascending identity order (the pagination #16's export pages over). The rules both
  backends must obey live here as shared functions, so an adapter cannot quietly define
  its own meaning for "immutable" or "can this user see it".
- `crates/catalog/catalog-contract`: 14 conformance rules in the same shape as the
  existing `storage_contract` crate, plus `reference::InMemoryCatalog`. Handles built
  from one catalog share stored state, so a reopened handle must serve reads from what
  is stored rather than from the process that wrote it.
- `crates/catalog/adapters/postgres`: `PostgresCatalog`, a migration runner, a
  `catalog_migrate` binary (`apply` / `reverse` / `status`) and a read-only `introspect`
  module. Connecting to a database with an empty migration ledger fails with
  `NotMigrated` rather than writing into an unmigrated schema.
- `migrations/0001_catalog_identities`: the catalog tables, identity CHECK regexes, the
  exactly-one-owner-context rule for albums, foreign keys, and a membership-event check
  that admits exactly the three change shapes the domain has.
- `migrations/0002_object_identity_immutability`: triggers that refuse any UPDATE of a
  written object row, so immutability holds for writers that never call this crate.
- `migrations/README.md`: the stub replaced with layout, runner ownership, how to run
  and reverse, how to add one, and the shape rules a new migration must keep.
- `.github/workflows/cargo-test.yml`: a `catalog-postgres` job with a `postgres:16`
  service that applies migrations from empty, runs the suite, then reverses and
  re-applies.

How it works:
Membership is stored only as its append-only event log and read back by replaying it, so
there is no mutable "who is in this family" row that could drift from the history that
created it. Validation judges the joined log rather than the batch in hand, which is what
makes an append that would leave a membership with no opening grant, a second grant over
a live record, or any change after a revocation fail before a byte is written - and it
returns the record the log projects to, so callers never hold a view the history does not
justify. The guarantees the catalog relies on are stated in the schema, not only in Rust:
identity columns are CHECK-bound to the qualified `u1:usr:…` form `archive_core` writes,
so the database itself refuses a wrong-kind identifier, and `tests/migrations.rs` asserts
over `information_schema` that every catalog column is text or an integer - no binary or
JSON column exists to put plaintext media or key material in. The workspace stays
synchronous: the adapter owns one tokio runtime per handle purely to drive
`tokio-postgres`, and queries are hand-written rather than an ORM, because `sqlx` would
want the database at compile time and an ORM would sit between the domain types and the
CHECK constraints that mirror them.

What's next:
#72, #18 and #19 can now build on `CatalogStore` instead of inventing storage, and #16's
export can page over `enumerate_objects`. Two limits are named in the PR: the adapter
connects without TLS, so a network-reachable deployment needs a TLS backend on
`tokio-postgres` first, and listing does two selects per entry where a join would do.

PR: https://github.com/ukiyo-p/ukiyo/pull/114