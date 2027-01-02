### pr-review
- time: 2027-01-02T13:35:06Z
- run: 53304117178
- mode: write
- status: RUN_UNSET
I reviewed 6 open PRs across `ukiyo-p/ukiyo` and `ukiyo-p/aeon`: 5 got a review and 1 was skipped because its current commit was already reviewed. The 5 reviews are posted on GitHub: one approval, three blocked and one needing discussion.

The sub-reviewers couldn't run `cargo test` in their sandboxes. So #126, #112, #111 and #101 were reviewed by reading the diff and checking CI at the current commit. For #114, I confirmed the CI failure myself in the run log. Review threads closed: 0.

## ukiyo-p/ukiyo#126 - HPKE ephemeral device-key wrapping

**Verdict**: approve-ready - no blockers.
reviewed: 2f150d8f1ecf

Since the last approval the only changes are a merge of main and a `Cargo.lock` refresh.

## ukiyo-p/ukiyo#114 - catalog persistence boundary

**Verdict**: blocked: workspace test CI fails at head
reviewed: 4b46a6ef7017

- [CRITICAL] crates/catalog/adapters/postgres/src/bin/catalog_migrate.rs:28 - The new binary uses `println!`/`eprintln!`. Main's new observability `no_bypass` test (merged in from main) rejects that, so the `test` job fails at this commit (run 53281880066). Merging would turn main's CI red.
- [ISSUE] crates/catalog/catalog-store/src/lib.rs:347 - Replay re-sorts events by (time, id) and accepts events older than the last stored one. A backdated change can rewrite history after a revocation. A revocation in the same second as its grant can be refused, so the member keeps access. This is the operator's still-open replay-ordering thread.
- [ISSUE] crates/catalog/adapters/postgres/src/migrate.rs:408 - The name recorded in the migration ledger is never compared with the migration file on disk. If a migration is swapped for another with the same version number, the wrong down script runs and apply skips the replacement without a word.
- [ISSUE] migrations/0002_object_identity_immutability.up.sql:22 - The immutability trigger only fires on UPDATE. INSERTs can still add metadata rows to an object that is already committed.

## ukiyo-p/ukiyo#112 - janitor retention and journaled deletion

**Verdict**: blocked: purge marks every copy Deleted but removes only one backend's payload
reviewed: 425a24513d7b

- [CRITICAL] services/janitor/src/lib.rs:1078 - `purge()` deletes the payload from one backend but marks every replica on every resource as Deleted. The audit record ends up false and ciphertext is left behind untracked.
- [ISSUE] services/janitor/src/lib.rs:875 - The restore window starts at the time the caller supplied, not when the release is recorded. A late request can be purgeable immediately.
- [ISSUE] services/janitor/src/lib.rs:1079 - The journal records the purge as done before the snapshot is saved. A crash in between leaves deleted copies still counted as durable.
- [ISSUE] services/janitor/src/lib.rs:1029 - Nothing locks the ledger directory. A second Janitor on the same ledger can restore an object that a stale first instance later destroys.
- [ISSUE] services/janitor/src/lib.rs:1114 - Purging never releases the `storage_requirement` pinned to the blob (from #107). The purged blob shows up as a deficit forever.

## ukiyo-p/ukiyo#111 - key hierarchy and album epochs

**Verdict**: blocked: device envelopes do not bind the grantor, so a relaying server can inject keys
reviewed: 96aa63fdbf59

- [CRITICAL] crates/key-hierarchy/src/lib.rs:369 - The wrapping-key context names only the recipient and version, not who granted the key. The receiving device has to trust a peer identity the server relays, so a malicious server can inject a key it knows. Two grantors writing to the same recipient and version also collide, and the second grant silently replaces the first.
- [ISSUE] crates/key-hierarchy/src/lib.rs:318 - `version` is never checked against the authorized device's own version. After a device re-keys, a grantor with stale device info can produce an envelope that claims the new version but is sealed under the old key.

## ukiyo-p/ukiyo#101 - archive inventory export

**Verdict**: discussion-needed
reviewed: 79d88917b8a6

- [ISSUE] crates/storage/storage-export/src/lib.rs:581 - Surviving copies whose id the export never listed skip the size check. After the metadata store is lost, a blob whose copies are all the wrong size is reported compliant, which contradicts the recovery doc.

## Skipped

- ukiyo-p/aeon#180 - skip:duplicate-sha. This commit was already reviewed; the thread cleanup ran and resolved 0.

For the operator: #111 and #112 only picked up merges from main since the last round. The key-hierarchy API/proof call (#111) and the janitor purge/lock/crash design call (#112) are still waiting on you.

## Summary

- **Reviewed 5 PRs:**
  - ukiyo-p/ukiyo#126 — https://github.com/ukiyo-p/ukiyo/pull/126 (approve-ready)
  - ukiyo-p/ukiyo#114 — https://github.com/ukiyo-p/ukiyo/pull/114 (blocked)
  - ukiyo-p/ukiyo#112 — https://github.com/ukiyo-p/ukiyo/pull/112 (blocked)
  - ukiyo-p/ukiyo#111 — https://github.com/ukiyo-p/ukiyo/pull/111 (blocked)
  - ukiyo-p/ukiyo#101 — https://github.com/ukiyo-p/ukiyo/pull/101 (discussion-needed)
- **Totals:** Reviewed 5, skipped 1 (dup-SHA: 1) of 6 PRs; 3 critical, 9 issues.
- **Delivered:** one combined message sent with `./notify`, and the log entry appended to `memory/logs/2027-01-02.md` (status `PR_REVIEW_OK`). No repo files were changed.
- **Follow-ups:**
  - #114 needs a rework for the CI break.
  - The operator's architecture calls on #111 and #112 are still pending.
