ℹ️ Feature Built - ukiyo-p/ukiyo #101

**Feature Built - 2026-12-29 - ukiyo-p/ukiyo**

Archive inventory and recovery export

Ukiyo can now write out a single text file that says what the archive holds and what each piece of it was promised, and read that file back after a failure to find out what survived. It answers two questions with no running services: *where are the copies*, and *was each one promised durability it can still be checked against*. The file is plain text and small, so an operator can keep it somewhere the payloads are not - a printout, a second machine, a cold drawer.

Why this matters:
Open GitHub issue #16 asked for exactly this, and its two blockers (#10 integrity tracking, #11 journaled jobs) are closed, so it was finally unblocked. Until now the archive's own recovery playbook (`docs/operations/recovery.md`) told operators to "inventory surviving resources and replicas" and "reconcile with exportable inventory" - but there was nothing to export, and nothing to reconcile against. Worse, the promise made about an object lived only in the live policy store: lose that store and you lose the ability to tell whether what you got back is what you were owed.

What was built:
- `crates/storage/storage-export/src/lib.rs`: a new crate that renders an export document from a storage snapshot plus the durability policy recorded for each blob, parses that document back, and verifies it against whatever inventory survived. It reports, per blob, which copies were confirmed and which were not - naming the reason: gone entirely, resource no longer present, moved to a different resource, changed size, or no longer verified/healthy/available.
- `docs/operations/archive-export.md`: the format reference (record layout, field rules, enum tags), what the key-material guarantee does and does not claim, and the six-step restore procedure that uses it.
- `Cargo.toml`: one workspace `members` line. Nothing else existing was edited, so the PR cannot collide with the eleven storage PRs already in review.

How it works:
The format reuses the idiom already in the repo's job journal: one record per line, tab-separated fields, `%XX` escapes, a version tag first, and a reader that fails closed. That meant no new dependency - the crate only pulls in `storage_model` and `storage_policy`. The security-relevant part is that durability requirements are **read from the export rather than recomputed from what happens to be available**: verification calls the existing policy evaluator with the promise the export carries, so a lost copy shows up as a deficit and an inventory too small to ever comply shows up as `Unsatisfiable` with a reason. That is REQ-STO-006 ("requirements never silently relaxed") applied to the recovery path instead of the repair path. Each copy additionally has to match its recorded size to count as confirmed, which the policy evaluator alone would not catch - a payload that changed underneath a still-`Verified` record reads as compliant one way and unconfirmed the other, and both are reported rather than only the comfortable one.

What's next:
The export carries recorded sizes, not content digests, because the storage model does not hold a digest yet - that lands with #17 (object encryption and per-object identity), and the doc's Limits section says so rather than overclaiming. The natural follow-on is wiring an export into the janitor/orchestrator runs (#87, #96) so inventory files are produced continuously instead of on demand.

PR: https://github.com/ukiyo-p/ukiyo/pull/101 (open - not merged; +1474 lines, so auto-merge will size-cap it and it needs CODEOWNER review)